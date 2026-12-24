#include "smb.h"
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PRINT_TIMEOUT 180
#ifdef SMB_TEST
#undef PRINT_TIMEOUT
#define PRINT_TIMEOUT 1
#undef SMB_BACKEND
#define SMB_BACKEND "./tests/fake_backend"
#endif

void smb_clear(void *ptr, size_t n) {
  volatile unsigned char *p = ptr;
  while (n--) *p++ = 0;
}

static bool alphanum(unsigned char c) {
  return (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

bool smb_valid_id(const char *id) {
  if (!id || strlen(id) != SMB_ID_LEN) return false;
  for (int i = 0; i < SMB_ID_LEN; i++) {
    char c = id[i];
    if (i == 8 || i == 13 || i == 18 || i == 23) {
      if (c != '-') return false;
    } else if (!(c >= '0' && c <= '9') && !(c >= 'a' && c <= 'f') &&
               !(c >= 'A' && c <= 'F')) return false;
  }
  return true;
}

bool smb_make_uri(char *out, size_t cap, const char *server, const char *share) {
  if (!out || !server || !*server || !share || !*share) return false;
  size_t len = strlen(server), n = strlen(share);
  if (len > 255 || n > 255 || !strcmp(share, ".") || !strcmp(share, "..")) return false;
  if (server[0] == '[' && server[len-1] == ']') {
    struct in6_addr addr;
    char host[256];
    memcpy(host, server+1, len-2);
    host[len-2] = 0;
    if (inet_pton(AF_INET6, host, &addr) != 1) return false;
  } else {
    if (!alphanum(server[0]) || !alphanum(server[len-1]) || strstr(server, "..")) return false;
    for (size_t i = 0; i < len; i++)
      if (!alphanum(server[i]) && !strchr("-._", server[i])) return false;
  }
  int k = snprintf(out, cap, "smb://%s/", server);
  if (k < 0 || (size_t)k >= cap) return false;
  size_t used = (size_t)k;
  const char hex[] = "0123456789ABCDEF";
  for (size_t i = 0; i < n; i++) {
    unsigned char c = (unsigned char)share[i];
    if (c < 32 || c == 127 || strchr("/\\", c)) return false;
    if (alphanum(c) || strchr("-._~", c)) {
      if (cap - used <= 1) return false;
      out[used++] = (char)c;
    } else {
      if (cap - used <= 3) return false;
      out[used++] = '%';
      out[used++] = hex[c >> 4];
      out[used++] = hex[c & 15];
    }
  }
  out[used] = 0;
  return true;
}

static void stop_backend(pid_t pid) {
  int status;
  kill(pid, SIGTERM);
  for (int i = 0; i < 10; i++) {
    pid_t r = waitpid(pid, &status, WNOHANG);
    if (r == pid || (r < 0 && errno == ECHILD)) return;
    usleep(50000);
  }
  kill(pid, SIGKILL);
  while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
}

// Run the system CUPS SMB backend once per complete ZjStream. No shell, no
// secondary queue, no password in argv or URI, no inherited job environment.
smb_result_t smb_print(const char *id, const char *file, int job_id,
                       smb_cancel_cb canceled, void *ctx) {
  if (!smb_valid_id(id)) return SMB_PROFILE_ERROR;
  if (canceled(ctx)) return SMB_CANCEL;
  struct stat st;
  int fd = open(file, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0) return SMB_FAILED;
  if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_size <= 0) {
    close(fd);
    return SMB_FAILED;
  }
  smb_profile_t p = {0};
  char uri[1120], user[540], pass[1050], job[24];
  smb_result_t result = SMB_FAILED;
  pid_t pid = -1;
  posix_spawn_file_actions_t actions;
  posix_spawnattr_t attr;
  if (!smb_load(id, &p)) { result = SMB_PROFILE_ERROR; goto done; }
  snprintf(uri, sizeof(uri), "DEVICE_URI=%s", p.uri);
  snprintf(user, sizeof(user), "AUTH_USERNAME=%s", p.user);
  snprintf(pass, sizeof(pass), "AUTH_PASSWORD=%s", p.password);
  snprintf(job, sizeof(job), "%d", job_id);
  char *args[] = {p.uri, job, "HP_M1132", "HP M1132", "1", "raw", NULL};
  char *env[] = {"PATH=/usr/bin:/bin:/usr/sbin:/sbin", "LANG=en_US.UTF-8",
                 "PRINTER=HP_M1132", "CONTENT_TYPE=application/vnd.cups-raw",
                 uri, p.user[0] ? "AUTH_INFO_REQUIRED=username,password" : "AUTH_INFO_REQUIRED=none",
                 p.user[0] ? user : NULL, p.user[0] ? pass : NULL, NULL};
  if (posix_spawnattr_init(&attr)) goto done;
  if (posix_spawn_file_actions_init(&actions)) { posix_spawnattr_destroy(&attr); goto done; }
  int err = 0;
#ifdef __APPLE__
  err = posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT);
#endif
  if (!err) err = posix_spawn_file_actions_adddup2(&actions, fd, STDIN_FILENO);
  if (!err) err = posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
  if (!err) err = posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
  if (canceled(ctx)) result = SMB_CANCEL;
  else if (!err && posix_spawn(&pid, SMB_BACKEND, &actions, &attr, args, env) != 0) pid = -1;
  posix_spawn_file_actions_destroy(&actions);
  posix_spawnattr_destroy(&attr);
done:
  smb_clear(&p, sizeof(p));
  smb_clear(pass, sizeof(pass));
  smb_clear(user, sizeof(user));
  close(fd);
  if (pid <= 0) return result;
  struct timespec start, now;
  if (clock_gettime(CLOCK_MONOTONIC, &start)) { stop_backend(pid); return SMB_FAILED; }
  for (;;) {
    int status;
    pid_t r = waitpid(pid, &status, WNOHANG);
    if (r == pid) {
      if (!WIFEXITED(status)) return SMB_FAILED;
      if (WEXITSTATUS(status) == 2) return SMB_AUTH; // CUPS_BACKEND_AUTH_REQUIRED
      return WEXITSTATUS(status) == 0 ? SMB_OK : SMB_FAILED;
    }
    if (r < 0 && errno != EINTR) return SMB_FAILED;
    if (canceled(ctx)) { stop_backend(pid); return SMB_CANCEL; }
    if (clock_gettime(CLOCK_MONOTONIC, &now) || now.tv_sec - start.tv_sec > PRINT_TIMEOUT ||
        (now.tv_sec - start.tv_sec == PRINT_TIMEOUT && now.tv_nsec >= start.tv_nsec)) {
      stop_backend(pid);
      return SMB_TIMEOUT;
    }
    usleep(100000);
  }
}
