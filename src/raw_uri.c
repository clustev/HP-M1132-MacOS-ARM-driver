#include "raw_uri.h"
#include <ctype.h>
#include <arpa/inet.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int m1132_parse_raw_uri(const char *uri, char *host, size_t host_size, int *port) {
  const char prefix[] = "m1132raw://";
  const char *p, *end, *colon = NULL;
  size_t len;
  long n = 9100;
  int bracketed = 0;
  char pbuf[8], *tail;
  if (!uri || !host || host_size < 2 || !port || strncmp(uri, prefix, sizeof(prefix)-1)) return 0;
  p = uri + sizeof(prefix)-1;
  if (!*p) return 0;
  if (*p == '[') {
    bracketed = 1;
    end = strchr(++p, ']');
    if (!end || end == p) return 0;
    len = (size_t)(end-p);
    if (end[1] == ':') colon = end + 1;
    else if (end[1] != '\0') return 0;
  } else {
    end = p + strcspn(p, "/?#");
    colon = memchr(p, ':', (size_t)(end-p));
    if (colon && memchr(colon+1, ':', (size_t)(end-colon-1))) return 0; /* require [] for IPv6 */
    len = (size_t)((colon ? colon : end)-p);
  }
  if (!len || len >= host_size) return 0;
  memcpy(host, p, len); host[len] = '\0';
  if (strpbrk(host, " \t\r\n@")) return 0;
  if (bracketed) {
    struct in6_addr addr;
    if (inet_pton(AF_INET6, host, &addr) != 1) return 0;
  } else {
    if (!isalnum((unsigned char)host[0]) || strstr(host, "..")) return 0;
    for (size_t i=0;i<len;i++)
      if (!isalnum((unsigned char)host[i]) && !strchr("-._", host[i])) return 0;
  }
  if (colon) {
    const char *ps = colon + 1;
    const char *pe = ps + strcspn(ps, "/?#");
    size_t plen = (size_t)(pe-ps);
    if (!plen || plen >= sizeof(pbuf)) return 0;
    memcpy(pbuf, ps, plen); pbuf[plen] = '\0';
    for (size_t i=0;i<plen;i++) if (!isdigit((unsigned char)pbuf[i])) return 0;
    n = strtol(pbuf, &tail, 10);
    if (*tail || n < 1 || n > 65535) return 0;
    if (*pe != '\0') return 0;
  } else if (!bracketed && *end != '\0') {
    return 0;
  }
  *port = (int)n;
  return 1;
}
