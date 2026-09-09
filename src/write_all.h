#ifndef M1132_WRITE_ALL_H
#define M1132_WRITE_ALL_H
#include <stdbool.h>
#include <stddef.h>
#include <sys/types.h>

typedef ssize_t (*m1132_write_cb_t)(void *ctx, const void *buffer, size_t bytes);
bool m1132_write_all(void *ctx, m1132_write_cb_t cb, const void *buffer, size_t bytes);
#endif
