#include "smb.h"
#include <assert.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static const char id[] = "BA123456-1234-1234-1234-123456789abc";
static bool guest;
bool smb_load(const char *key, smb_profile_t *p) {
  if (strcmp(key, id)) return false;
  strcpy(p->uri, "smb://pc/HP%20M1132");
  if (!guest) {
    strcpy(p->user, "DOMAIN\\testuser");
    strcpy(p->password, "FakePass !@#$%&'");
  }
  return true;
}

static bool canceled(void *arg) {
  return arg && --*(int *)arg <= 0;
}

int main(void) {
  char uri[1100];
  assert(smb_valid_id(id) && !smb_valid_id("..") && !smb_valid_id(NULL));
  assert(smb_make_uri(uri, sizeof(uri), "pc.home", "HP №1 #50%"));
  assert(!strcmp(uri, "smb://pc.home/HP%20%E2%84%961%20%2350%25"));
  assert(smb_make_uri(uri, sizeof(uri), "[fd00::1]", "HP"));
  assert(smb_make_uri(uri, sizeof(uri), "192.168.1.10", "HP"));
  const char *bad[] = {"", "a@b", "pc/path", "smb://pc", "host:445", "[::::]", "pc\n"};
  for (size_t i = 0; i < sizeof(bad)/sizeof(*bad); i++)
    assert(!smb_make_uri(uri, sizeof(uri), bad[i], "HP"));
  assert(!smb_make_uri(uri, sizeof(uri), "pc", ""));
  assert(!smb_make_uri(uri, sizeof(uri), "pc", "a\\b"));
  assert(!smb_make_uri(uri, sizeof(uri), "pc", "../q"));
  assert(!smb_make_uri(uri, 10, "pc", "HP"));
  char path[] = "/tmp/m1132-test-XXXXXX";
  int fd = mkstemp(path);
  assert(fd >= 0);
  assert(smb_print(id, path, 1, canceled, NULL) == SMB_FAILED);
  unsigned char data[65537];
  for (size_t i = 0; i < sizeof(data); i++) data[i] = (unsigned char)i;
  assert(write(fd, data, sizeof(data)) == (ssize_t)sizeof(data));
  close(fd);
  setenv("PARENT_TEST_TOKEN", "test", 1);
  assert(smb_print(id, path, 1, canceled, NULL) == SMB_OK);
  guest = true;
  assert(smb_print(id, path, 2, canceled, NULL) == SMB_OK);
  guest = false;
  assert(smb_print(id, path, 3, canceled, NULL) == SMB_AUTH);
  assert(smb_print(id, path, 4, canceled, NULL) == SMB_FAILED);
  assert(smb_print(id, path, 5, canceled, NULL) == SMB_TIMEOUT);
  int count = 1;
  assert(smb_print(id, path, 5, canceled, &count) == SMB_CANCEL);
  count = 4;
  assert(smb_print(id, path, 5, canceled, &count) == SMB_CANCEL);
  assert(smb_print("AA123456-1234-1234-1234-123456789abc", path, 1, canceled, NULL) == SMB_PROFILE_ERROR);
  unlink(path);
  puts("SMB: URI, backend, authentication, cancellation, timeout OK");
  return 0;
}
