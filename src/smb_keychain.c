#include "smb.h"
#include <Security/Security.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

// This daemon runs outside user login sessions. Explicitly target the system
// file keychain, never the setup user's login or iCloud keychain.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static const char service[] = "com.alessia.hp-m1132.smb.v1";

static SecKeychainRef system_keys(void) {
  SecKeychainRef keys = NULL;
  if (geteuid() || SecKeychainSetUserInteractionAllowed(false) != errSecSuccess ||
      SecKeychainOpen("/Library/Keychains/System.keychain", &keys) != errSecSuccess)
    return NULL;
  return keys;
}

bool smb_load(const char *id, smb_profile_t *profile) {
  if (!smb_valid_id(id)) return false;
  SecKeychainRef keys = system_keys();
  if (!keys) return false;
  UInt32 size = 0;
  void *data = NULL;
  OSStatus rc = SecKeychainFindGenericPassword(keys, sizeof(service)-1, service,
                                               SMB_ID_LEN, id, &size, &data, NULL);
  bool ok = rc == errSecSuccess && data && size == sizeof(*profile);
  if (ok) {
    memcpy(profile, data, size);
    ok = !strncmp(profile->uri, "smb://", 6) &&
         !profile->uri[sizeof(profile->uri)-1] &&
         !profile->user[sizeof(profile->user)-1] &&
         !profile->password[sizeof(profile->password)-1];
  }
  if (data) {
    smb_clear(data, size);
    SecKeychainItemFreeContent(NULL, data);
  }
  CFRelease(keys);
  return ok;
}

// Only the setup script calls these commands. The password arrives via a pipe.
int smb_profile_command(int argc, char **argv) {
  if (argc < 3 || !smb_valid_id(argv[2]) || geteuid()) return 64;
  const char *id = argv[2];
  bool remove = !strcmp(argv[1], "--smb-remove");
  smb_profile_t profile = {0};
  if (remove) {
    if (argc != 3) return 64;
  } else {
    if (argc != 6 || strcmp(argv[1], "--smb-save") ||
        !smb_make_uri(profile.uri, sizeof(profile.uri), argv[3], argv[4]) ||
        strlen(argv[5]) >= sizeof(profile.user) || strpbrk(argv[5], "\r\n\t")) {
      fputs("Проверь сервер, имя общего принтера и логин Windows.\n", stderr);
      return 64;
    }
    strcpy(profile.user, argv[5]);
    if (*profile.user) {
      size_t n = fread(profile.password, 1, sizeof(profile.password), stdin);
      if (ferror(stdin) || n < 2 || n >= sizeof(profile.password) ||
          profile.password[n-1] != '\n' || memchr(profile.password, 0, n) ||
          memchr(profile.password, '\r', n) || memchr(profile.password, '\n', n-1)) {
        smb_clear(&profile, sizeof(profile));
        fputs("Ввод пароля отменён или пароль недопустим.\n", stderr);
        return 65;
      }
      profile.password[n-1] = 0;
    }
  }

  SecKeychainRef keys = system_keys();
  OSStatus rc = errSecNotAvailable;
  if (keys && remove) {
    SecKeychainItemRef item = NULL;
    rc = SecKeychainFindGenericPassword(keys, sizeof(service)-1, service,
                                        SMB_ID_LEN, id, NULL, NULL, &item);
    if (rc == errSecItemNotFound) rc = errSecSuccess;
    else if (rc == errSecSuccess) rc = SecKeychainItemDelete(item);
    if (item) CFRelease(item);
  } else if (keys) {
    rc = SecKeychainAddGenericPassword(keys, sizeof(service)-1, service, SMB_ID_LEN,
                                       id, sizeof(profile), &profile, NULL);
  }
  smb_clear(&profile, sizeof(profile));
  if (keys) CFRelease(keys);
  if (rc != errSecSuccess) {
    fprintf(stderr, "Ошибка системной Связки ключей (%d).\n", (int)rc);
    return 74;
  }
  return 0;
}
#pragma clang diagnostic pop
