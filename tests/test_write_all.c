#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include "write_all.h"

typedef struct {
  unsigned char out[64];
  size_t used;
  size_t max_chunk;
  int calls;
  int eintr_once;
  int fail_after;
} sink_t;

static ssize_t sink_write(void *ctx, const void *buffer, size_t bytes) {
  sink_t *s = (sink_t *)ctx;
  s->calls++;
  if (s->eintr_once) {
    s->eintr_once = 0;
    errno = EINTR;
    return -1;
  }
  if (s->fail_after >= 0 && (int)s->used >= s->fail_after) {
    errno = EPIPE;
    return -1;
  }
  size_t n = bytes;
  if (n > s->max_chunk) n = s->max_chunk;
  memcpy(s->out + s->used, buffer, n);
  s->used += n;
  return (ssize_t)n;
}

static ssize_t zero_write(void *ctx, const void *buffer, size_t bytes) {
  (void)ctx; (void)buffer; (void)bytes;
  return 0;
}

int main(void) {
  static const unsigned char input[] = "0123456789abcdef";
  sink_t s = { .max_chunk = 3, .fail_after = -1 };
  assert(m1132_write_all(&s, sink_write, input, sizeof(input) - 1));
  assert(s.used == sizeof(input) - 1);
  assert(!memcmp(s.out, input, sizeof(input) - 1));
  assert(s.calls > 1);

  memset(&s, 0, sizeof(s));
  s.max_chunk = 4;
  s.fail_after = -1;
  s.eintr_once = 1;
  assert(m1132_write_all(&s, sink_write, input, sizeof(input) - 1));
  assert(!memcmp(s.out, input, sizeof(input) - 1));

  errno = 0;
  assert(!m1132_write_all(NULL, zero_write, input, sizeof(input) - 1));
  assert(errno == EIO);

  memset(&s, 0, sizeof(s));
  s.max_chunk = 4;
  s.fail_after = 4;
  assert(!m1132_write_all(&s, sink_write, input, sizeof(input) - 1));
  assert(errno == EPIPE);

  puts("write all: ok");
  return 0;
}
