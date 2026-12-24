// Use Apple's local CUPS scheduler, not the driver's bundled PAPPL client.
// Keep the machine-readable output independent of macOS display language.
#include <cups/cups.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <string.h>
#include <strings.h>

static char queue[128] = "HP_M1132_Native";
static char target[200] = "ipp://localhost:8132/ipp/print/HP_M1132";

static int describe(const char *uri, int state) {
  if (!uri || !state) {
    fputs("CUPS did not return the queue address or state.\n", stderr);
    return 70;
  }
  if (strcmp(uri, target)) {
    fputs("The printer name is already used by another queue. Check Printers & Scanners.\n", stderr);
    return 73;
  }
  puts(state == IPP_PSTATE_STOPPED ? "paused" : "enabled");
  return 0;
}

static int inspect(ipp_t *response) {
  const char *attrsName = NULL, *uri = NULL;
  int state = 0;
  ipp_attribute_t *attr = ippFirstAttribute(response);
  while (attr) {
    if (ippGetGroupTag(attr) != IPP_TAG_PRINTER) {
      attr = ippNextAttribute(response);
      continue;
    }
    attrsName = uri = NULL;
    state = 0;
    while (attr && ippGetGroupTag(attr) == IPP_TAG_PRINTER) {
      const char *name = ippGetName(attr);
      if (name && !strcmp(name, "printer-name"))
        attrsName = ippGetString(attr, 0, NULL);
      else if (name && !strcmp(name, "device-uri"))
        uri = ippGetString(attr, 0, NULL);
      else if (name && !strcmp(name, "printer-state"))
        state = ippGetInteger(attr, 0);
      attr = ippNextAttribute(response);
    }
    if (attrsName && !strcasecmp(attrsName, queue))
      return describe(uri, state);
  }
  puts("missing");
  return 0;
}

// The diagnostic sheet goes straight to the local driver. No scheduler
// resubmission, no settings from lpoptions and no retry on a lost response.
static int send_test(const char *file) {
  const char *path = strstr(target, "/ipp/print/");
  FILE *fp = fopen(file, "rb");
  if (!fp) return 66;
  struct stat st;
  if (fstat(fileno(fp), &st) || st.st_size <= 0 || st.st_size > 16 * 1024 * 1024) {
    fclose(fp);
    return 66;
  }
  http_t *http = httpConnect2("localhost", 8132, NULL, AF_UNSPEC, HTTP_ENCRYPTION_NEVER, 1, 3000, NULL);
  if (!http) {
    fclose(fp);
    fputs("Print service is unavailable.\n", stderr);
    return 69;
  }
  ipp_t *request = ippNewRequest(IPP_OP_PRINT_JOB);
  ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI, "printer-uri", NULL,
               target);
  ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME, "requesting-user-name", NULL, cupsUser());
  ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME, "job-name", NULL, "HP M1132 Test");
  ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_MIMETYPE, "document-format", NULL, "image/pwg-raster");
  ippAddInteger(request, IPP_TAG_JOB, IPP_TAG_INTEGER, "copies", 1);
  ippAddString(request, IPP_TAG_JOB, IPP_TAG_KEYWORD, "print-color-mode", NULL, "monochrome");
  ippAddString(request, IPP_TAG_JOB, IPP_TAG_KEYWORD, "media", NULL, "iso_a4_210x297mm");
  ippAddString(request, IPP_TAG_JOB, IPP_TAG_KEYWORD, "sides", NULL, "one-sided");
  size_t left = (size_t)st.st_size;
  http_status_t status = cupsSendRequest(http, request, path, ippLength(request) + left);
  ippDelete(request);
  char buf[65536];
  while (left && status == HTTP_STATUS_CONTINUE) {
    size_t chunk = left < sizeof(buf) ? left : sizeof(buf);
    size_t n = fread(buf, 1, chunk, fp);
    if (n != chunk || ferror(fp)) break;
    status = cupsWriteRequestData(http, buf, n);
    left -= n;
  }
  fclose(fp);
  ipp_t *reply = !left && status == HTTP_STATUS_CONTINUE ? cupsGetResponse(http, path) : NULL;
  int rc = 75;
  if (reply && ippGetStatusCode(reply) <= IPP_STATUS_OK_CONFLICTING) {
    ipp_attribute_t *id = ippFindAttribute(reply, "job-id", IPP_TAG_INTEGER);
    if (id && ippGetInteger(id, 0) > 0) {
      printf("%d\n", ippGetInteger(id, 0));
      rc = 0;
    }
  }
  if (rc) fputs("No confirmation from the service. Check the queue before retrying.\n", stderr);
  ippDelete(reply);
  httpClose(http);
  return rc;
}

// Job numbers can repeat across printers. Query the selected IPP resource.
static int job_state(const char *number) {
  char *end;
  long id = strtol(number, &end, 10);
  if (*end || id < 1 || id > 2147483647) return 64;
  http_t *http = httpConnect2("localhost", 8132, NULL, AF_UNSPEC, HTTP_ENCRYPTION_NEVER, 1, 2000, NULL);
  if (!http) return 69;
  ipp_t *request = ippNewRequest(IPP_OP_GET_JOB_ATTRIBUTES);
  ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI, "printer-uri", NULL, target);
  ippAddInteger(request, IPP_TAG_OPERATION, IPP_TAG_INTEGER, "job-id", (int)id);
  ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME, "requesting-user-name", NULL, cupsUser());
  ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD, "requested-attributes", NULL, "job-state");
  ipp_t *reply = cupsDoRequest(http, request, strstr(target, "/ipp/print/"));
  int rc = 69;
  if (reply && ippGetStatusCode(reply) <= IPP_STATUS_OK_CONFLICTING) {
    ipp_attribute_t *state = ippFindAttribute(reply, "job-state", IPP_TAG_ENUM);
    if (state) {
      int value = ippGetInteger(state, 0);
      puts(value == IPP_JSTATE_COMPLETED ? "done" : value == IPP_JSTATE_CANCELED ||
           value == IPP_JSTATE_ABORTED ? "failed" : "pending");
      rc = 0;
    }
  }
  ippDelete(reply);
  httpClose(http);
  return rc;
}

int main(int argc, char **argv) {
  if (argc >= 3 && !strcmp(argv[1], "--queue")) {
    const char *q = argv[2];
    if (strncmp(q, "HP_M1132_", 9) || strlen(q) >= sizeof(queue) ||
        strspn(q, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_") != strlen(q))
      return 64;
    snprintf(queue, sizeof(queue), "%s", q);
    if (strcmp(q, "HP_M1132_Native"))
      snprintf(target, sizeof(target), "ipp://localhost:8132/ipp/print/%s", q);
    argc -= 2;
    argv += 2;
  }
  if (argc == 3 && !strcmp(argv[1], "--job")) return job_state(argv[2]);
  if (argc == 3 && !strcmp(argv[1], "--test")) return send_test(argv[2]);
  if (argc != 1) return 64;
  const char *attrs[] = {"printer-name", "device-uri", "printer-state"};
  ipp_t *request = ippNewRequest(IPP_OP_CUPS_GET_PRINTERS);
  ippAddStrings(request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD, "requested-attributes",
                3, NULL, attrs);
  ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME, "requesting-user-name",
               NULL, cupsUser());
  ipp_t *reply = cupsDoRequest(CUPS_HTTP_DEFAULT, request, "/");
  ipp_status_t status = reply ? ippGetStatusCode(reply) : cupsLastError();
  int rc;
  if (reply && status == IPP_STATUS_ERROR_NOT_FOUND) {
    puts("missing");
    rc = 0;
  } else if (!reply || status > IPP_STATUS_OK_CONFLICTING) {
    fprintf(stderr, "Could not query the CUPS printer list. %s (IPP 0x%04x)\n",
            cupsLastErrorString(), (unsigned)status);
    rc = 69;
  } else {
    rc = inspect(reply);
  }
  ippDelete(reply);
  return rc;
}
