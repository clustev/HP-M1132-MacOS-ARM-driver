#include "write_all.h"
#include <errno.h>

bool m1132_write_all(void *ctx, m1132_write_cb_t cb, const void *buffer, size_t bytes) {
  const unsigned char *ptr = (const unsigned char *)buffer;
  size_t left = bytes;
  if (!cb || (!buffer && bytes)) {
    errno = EINVAL;
    return false;
  }
  while (left > 0) {
    ssize_t n = cb(ctx, ptr, left);
    if (n < 0) {
      if (errno == EINTR) continue;
      return false;
    }
    if (n == 0 || (size_t)n > left) {
      errno = EIO;
      return false;
    }
    ptr += (size_t)n;
    left -= (size_t)n;
  }
  return true;
}
