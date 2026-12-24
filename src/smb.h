#ifndef M1132_SMB_H
#define M1132_SMB_H
#include <stdbool.h>
#include <stddef.h>

#define SMB_PREFIX "m1132smb://localhost/"
#define SMB_BACKEND "/usr/libexec/cups/backend/smb"
#define SMB_ID_LEN 36
typedef struct {
  char uri[1100], user[512], password[1024];
} smb_profile_t;

typedef bool (*smb_cancel_cb)(void *);
typedef enum {
  SMB_OK, SMB_CANCEL, SMB_TIMEOUT, SMB_AUTH, SMB_FAILED, SMB_PROFILE_ERROR
} smb_result_t;

bool smb_valid_id(const char *id);
bool smb_make_uri(char *out, size_t cap, const char *server, const char *share);
int smb_profile_command(int argc, char **argv);
bool smb_load(const char *id, smb_profile_t *profile);
void smb_clear(void *ptr, size_t n);
smb_result_t smb_print(const char *id, const char *file, int job_id,
                       smb_cancel_cb canceled, void *ctx);
#endif
