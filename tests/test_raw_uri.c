#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "raw_uri.h"
int main(void) {
  char h[256]; int p;
  assert(m1132_parse_raw_uri("m1132raw://192.168.1.1:9100",h,sizeof(h),&p) && !strcmp(h,"192.168.1.1") && p==9100);
  assert(m1132_parse_raw_uri("m1132raw://router.local",h,sizeof(h),&p) && !strcmp(h,"router.local") && p==9100);
  assert(m1132_parse_raw_uri("m1132raw://[fd00::1]",h,sizeof(h),&p) && !strcmp(h,"fd00::1") && p==9100);
  assert(m1132_parse_raw_uri("m1132raw://[fd00::1]:9101",h,sizeof(h),&p) && !strcmp(h,"fd00::1") && p==9101);
  assert(!m1132_parse_raw_uri("socket://192.168.1.1:9100",h,sizeof(h),&p));
  assert(!m1132_parse_raw_uri("m1132raw://host:99999",h,sizeof(h),&p));
  assert(!m1132_parse_raw_uri("m1132raw://user@host:9100",h,sizeof(h),&p));
  assert(!m1132_parse_raw_uri("m1132raw://host:9100/path",h,sizeof(h),&p));
  assert(!m1132_parse_raw_uri("m1132raw://host?x=1",h,sizeof(h),&p));
  assert(!m1132_parse_raw_uri("m1132raw://fd00::1",h,sizeof(h),&p));
  assert(!m1132_parse_raw_uri("m1132raw://[fd00::1]/path",h,sizeof(h),&p));
  assert(!m1132_parse_raw_uri("m1132raw://[fd00::1",h,sizeof(h),&p));
  assert(!m1132_parse_raw_uri("m1132raw://[not-ip]:9100",h,sizeof(h),&p));
  assert(!m1132_parse_raw_uri("m1132raw://[bad/path]:9100",h,sizeof(h),&p));
  assert(!m1132_parse_raw_uri("m1132raw://[::::]",h,sizeof(h),&p));
  assert(!m1132_parse_raw_uri("m1132raw://router]",h,sizeof(h),&p));
  puts("raw uri: ok");
  return 0;
}
