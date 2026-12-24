// SPDX-License-Identifier: GPL-2.0-or-later
//
// DNS-SD publisher for an eSCL service. The Swift HTTP handler independently
// rejects all clients whose source address is not one of this Mac's addresses.
#include <dns_sd.h>
#include <arpa/inet.h>
#include <pthread.h>
#include <sys/select.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static DNSServiceRef service_ref;

static void registration_reply(DNSServiceRef ref, DNSServiceFlags flags,
                               DNSServiceErrorType error, const char *name,
                               const char *type, const char *domain, void *ctx) {
  (void)ref; (void)flags; (void)ctx;
  if (error == kDNSServiceErr_NoError)
    fprintf(stderr, "Bonjour: %s.%s%s registered locally\n", name, type, domain);
  else
    fprintf(stderr, "Bonjour registration failed: %d\n", error);
}

static void *process_dns_sd(void *unused) {
  (void)unused;
  int fd = DNSServiceRefSockFD(service_ref);
  while (fd >= 0) {
    fd_set readers;
    FD_ZERO(&readers);
    FD_SET(fd, &readers);
    int result = select(fd + 1, &readers, NULL, NULL, NULL);
    if (result > 0 && FD_ISSET(fd, &readers)) {
      if (DNSServiceProcessResult(service_ref) != kDNSServiceErr_NoError) break;
    } else if (result < 0) break;
  }
  return NULL;
}

int m1132_publish_local_escl(const char *name, const char *uuid, uint16_t port) {
  TXTRecordRef txt;
  TXTRecordCreate(&txt, 0, NULL);
  const char *model = "HP LaserJet Professional M1132 MFP";
  char admin_url[64];
  snprintf(admin_url, sizeof(admin_url), "http://localhost:%u", port);
  struct { const char *key; const char *value; } records[] = {
    {"txtvers", "1"}, {"vers", "2.63"}, {"rs", "eSCL"},
    {"ty", model}, {"uuid", uuid}, {"adminurl", admin_url},
    {"pdl", "image/jpeg,application/pdf,image/png"},
    {"cs", "color,grayscale,binary"},
    {"is", "platen"}, {"duplex", "F"}, {"note", ""},
    {"representation", ""}
  };
  for (size_t i = 0; i < sizeof(records) / sizeof(records[0]); i++) {
    DNSServiceErrorType e = TXTRecordSetValue(&txt, records[i].key,
      (uint8_t)strlen(records[i].value), records[i].value);
    if (e != kDNSServiceErr_NoError) {
      TXTRecordDeallocate(&txt);
      return e;
    }
  }
  DNSServiceErrorType err = DNSServiceRegister(&service_ref, 0,
    kDNSServiceInterfaceIndexLocalOnly, name, "_uscan._tcp", "local.",
    NULL, htons(port), TXTRecordGetLength(&txt), TXTRecordGetBytesPtr(&txt),
    registration_reply, NULL);
  TXTRecordDeallocate(&txt);
  if (err != kDNSServiceErr_NoError) return err;
  pthread_t worker;
  if (pthread_create(&worker, NULL, process_dns_sd, NULL)) {
    DNSServiceRefDeallocate(service_ref);
    service_ref = NULL;
    return -1;
  }
  pthread_detach(worker);
  return 0;
}
