// Use Apple's local CUPS scheduler, not the driver's bundled PAPPL client.
// Keep the machine-readable output independent of macOS display language.
#include <cups/cups.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>

static int describe(const char *uri, int state) {
  if (!uri || !state) {
    fputs("CUPS не вернул адрес или состояние HP_M1132_Native.\n", stderr);
    return 70;
  }
  if (strcmp(uri, "ipp://localhost:8132/ipp/print/HP_M1132")) {
    fputs("Имя HP_M1132_Native уже занято другой очередью. Проверьте раздел «Принтеры и сканеры».\n", stderr);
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
    if (attrsName && !strcasecmp(attrsName, "HP_M1132_Native"))
      return describe(uri, state);
  }
  puts("missing");
  return 0;
}

int main(void) {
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
    fprintf(stderr, "Не удалось запросить список принтеров CUPS. %s (IPP 0x%04x)\n",
            cupsLastErrorString(), (unsigned)status);
    rc = 69;
  } else {
    rc = inspect(reply);
  }
  ippDelete(reply);
  return rc;
}
