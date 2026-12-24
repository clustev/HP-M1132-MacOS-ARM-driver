#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
  if (argc != 6 || !getenv("DEVICE_URI") || strcmp(argv[0], getenv("DEVICE_URI")) ||
      strcmp(argv[0], "smb://pc/HP%20M1132") || strcmp(argv[4], "1") ||
      getenv("PARENT_TEST_TOKEN") || !getenv("AUTH_INFO_REQUIRED")) return 1;
  for (int i = 0; i < argc; i++)
    if (strstr(argv[i], "FakePass") || strstr(argv[i], "testuser")) return 1;
  if (!strcmp(argv[1], "2")) {
    if (getenv("AUTH_PASSWORD") || getenv("AUTH_USERNAME") ||
        strcmp(getenv("AUTH_INFO_REQUIRED"), "none")) return 1;
  } else if (!getenv("AUTH_PASSWORD") || !getenv("AUTH_USERNAME") ||
             strcmp(getenv("AUTH_USERNAME"), "DOMAIN\\testuser") ||
             strcmp(getenv("AUTH_PASSWORD"), "FakePass !@#$%&'") ||
             strcmp(getenv("AUTH_INFO_REQUIRED"), "username,password")) return 1;
  if (!strcmp(argv[1], "3")) return 2;
  if (!strcmp(argv[1], "4")) return 1;
  if (!strcmp(argv[1], "5")) { sleep(8); return 0; }
  for (int i = 0; i < 65537; i++)
    if (getchar() != (i & 255)) return 1;
  return getchar() == EOF ? 0 : 1;
}
