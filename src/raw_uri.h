#ifndef M1132_RAW_URI_H
#define M1132_RAW_URI_H
#include <stddef.h>
int m1132_parse_raw_uri(const char *uri, char *host, size_t host_size, int *port);
#endif
