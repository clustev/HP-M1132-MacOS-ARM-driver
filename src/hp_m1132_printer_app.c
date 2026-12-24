#if defined(__APPLE__) && !defined(_DARWIN_C_SOURCE)
#  define _DARWIN_C_SOURCE 1
#endif
#include <pappl/pappl.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <sys/stat.h>
#include <sys/socket.h>
#include <netdb.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <time.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "m1132_options.h"
#include "raw_uri.h"
#include "write_all.h"
#include "smb.h"

#ifndef VERSION
#  define VERSION "0.13.0-alpha13"
#endif
#if CUPS_VERSION_MAJOR < 3
#  define cups_page_header_t cups_page_header2_t
#endif

typedef struct {
  int encoder_fd;
  char zjs_path[PATH_MAX];
  pid_t encoder_pid;
  int zjs_fd;
  size_t row_bytes;
  unsigned width, height, rows, pages;
  char paper[8], source[8], media_type[8], density[8];
  bool draft, encoder_started, encoder_ok, usb_transport;
} m1132_job_t;

typedef struct {
  int fd;
} m1132_raw_device_t;

static int connect_tcp(const char *host, int port, int *gai) {
  char port_string[16];
  int fd = -1, saved_errno = ECONNREFUSED;
  struct addrinfo hints, *addrs = NULL, *addr;
  memset(&hints, 0, sizeof(hints));
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  hints.ai_protocol = IPPROTO_TCP;
  snprintf(port_string, sizeof(port_string), "%d", port);

  *gai = getaddrinfo(host, port_string, &hints, &addrs);
  if (*gai != 0) return -1;

  for (addr = addrs; addr; addr = addr->ai_next) {
    fd = socket(addr->ai_family, addr->ai_socktype, addr->ai_protocol);
    if (fd < 0) { saved_errno = errno; continue; }

    int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
      saved_errno = errno; close(fd); fd = -1; continue;
    }

    int rc = connect(fd, addr->ai_addr, addr->ai_addrlen);
    if (rc < 0 && errno == EINPROGRESS) {
      struct pollfd pfd = { fd, POLLOUT, 0 };
      do { rc = poll(&pfd, 1, 5000); } while (rc < 0 && errno == EINTR);
      if (rc > 0) {
        int soerr = 0;
        socklen_t solen = sizeof(soerr);
        if (pfd.revents & (POLLERR | POLLHUP | POLLNVAL)) {
          if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &soerr, &solen) < 0 || soerr == 0)
            soerr = ECONNRESET;
          errno = soerr;
          rc = -1;
        } else if (!(pfd.revents & POLLOUT)) {
          errno = EIO;
          rc = -1;
        } else {
          if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &soerr, &solen) < 0) soerr = errno;
          if (soerr) { errno = soerr; rc = -1; }
          else rc = 0;
        }
      } else if (rc == 0) {
        errno = ETIMEDOUT;
        rc = -1;
      }
    }

    if (rc == 0) {
      /* Keep the socket non-blocking. m1132_raw_write() owns the write timeout. */
      int one = 1;
      (void)setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
#ifdef SO_NOSIGPIPE
      (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
      break;
    }

    saved_errno = errno;
    close(fd);
    fd = -1;
  }
  freeaddrinfo(addrs);

  if (fd < 0) errno = saved_errno;
  return fd;
}

/* Only the server that actually delivers jobs can prove it has LAN access.
 * The helper arms one request during "add", never during normal state load.
 * Hold the reply file open so a late worker cannot answer a later setup. */
typedef struct {
  char host[256];
  int port, reply;
} network_check_t;

static void *check_connection(void *arg) {
  network_check_t *check = arg;
  char status = 'F';
  struct timespec start, now;
  clock_gettime(CLOCK_MONOTONIC, &start);
  for (;;) {
    int gai, fd = connect_tcp(check->host, check->port, &gai);
    if (fd >= 0) {
      close(fd); /* zero bytes, never submit a job */
      status = 'Y';
      break;
    }
    int err = errno;
    if (gai || (err != EHOSTUNREACH && err != ENETUNREACH && err != EHOSTDOWN &&
                err != ENETDOWN && err != EPERM && err != EACCES)) break;
    /* macOS can return EHOSTUNREACH while its privacy dialog is open. */
    status = 'D';
    clock_gettime(CLOCK_MONOTONIC, &now);
    if (now.tv_sec - start.tv_sec >= 35) break;
    sleep(1);
  }
  fprintf(stderr, "M1132 network preflight pid=%ld result=%c\n", (long)getpid(), status);
  (void)write(check->reply, &status, 1);
  close(check->reply);
  free(check);
  return NULL;
}

static bool serving;
static void check_during_add(const char *uri) {
  if (!serving || !uri) return;
  int dir = open("lib/configuring", O_DIRECTORY | O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
  if (dir < 0) return;
  int request = openat(dir, "probe", O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
  char expected[320], target[320];
  FILE *fp = request < 0 ? NULL : fdopen(request, "r");
  if (!fp) {
    if (request >= 0) close(request);
    close(dir);
    return;
  }
  bool match = fgets(expected, sizeof(expected), fp) && fgets(target, sizeof(target), fp);
  fclose(fp);
  if (match) {
    expected[strcspn(expected, "\n")] = target[strcspn(target, "\n")] = 0;
    match = !strcmp(uri, expected);
  }
  if (match) {
    network_check_t *check = calloc(1, sizeof(*check));
    if (check && m1132_parse_raw_uri(target, check->host, sizeof(check->host), &check->port)) {
      check->reply = openat(dir, "answer", O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0600);
      if (check->reply >= 0) {
        pthread_t thread;
        if (!pthread_create(&thread, NULL, check_connection, check)) {
          pthread_detach(thread);
          check = NULL;
        } else {
          (void)write(check->reply, "F", 1);
          close(check->reply);
        }
      }
    }
    free(check);
  }
  close(dir);
}

static bool m1132_raw_open(pappl_device_t *device, const char *device_uri, const char *name) {
  char host[256];
  int port, gai;
  m1132_raw_device_t *raw = NULL;
  (void)name;

  if (!m1132_parse_raw_uri(device_uri, host, sizeof(host), &port)) {
    papplDeviceError(device, "Invalid M1132 RAW URI '%s'.", device_uri ? device_uri : "(null)");
    return false;
  }

  int fd = connect_tcp(host, port, &gai);
  if (fd < 0) {
    if (gai) papplDeviceError(device, "Unable to resolve RAW host '%s': %s", host, gai_strerror(gai));
    else papplDeviceError(device, "Unable to connect one-way RAW transport to %s:%d: %s", host, port, strerror(errno));
    return false;
  }

  raw = (m1132_raw_device_t *)calloc(1, sizeof(*raw));
  if (!raw) {
    close(fd);
    papplDeviceError(device, "Unable to allocate RAW transport state.");
    return false;
  }
  raw->fd = fd;
  papplDeviceSetData(device, raw);
  return true;
}

static void m1132_raw_close(pappl_device_t *device) {
  m1132_raw_device_t *raw = (m1132_raw_device_t *)papplDeviceGetData(device);
  if (!raw) return;
  if (raw->fd >= 0) {
    (void)shutdown(raw->fd, SHUT_WR); /* send FIN, deliberately do not read/wait */
    close(raw->fd);
  }
  free(raw);
  papplDeviceSetData(device, NULL);
}

static ssize_t m1132_raw_write(pappl_device_t *device, const void *buffer, size_t bytes) {
  m1132_raw_device_t *raw = (m1132_raw_device_t *)papplDeviceGetData(device);
  const unsigned char *ptr = (const unsigned char *)buffer;
  size_t total = 0;
  if (!raw || raw->fd < 0) { errno = ENOTCONN; return -1; }

  while (total < bytes) {
#ifdef MSG_NOSIGNAL
    ssize_t n = send(raw->fd, ptr + total, bytes - total, MSG_NOSIGNAL);
#else
    ssize_t n = send(raw->fd, ptr + total, bytes - total, 0);
#endif
    if (n > 0) { total += (size_t)n; continue; }
    if (n < 0 && errno == EINTR) continue;
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
      struct pollfd pfd = { raw->fd, POLLOUT, 0 };
      int rc;
      do { rc = poll(&pfd, 1, 10000); } while (rc < 0 && errno == EINTR);
      if (rc > 0 && (pfd.revents & POLLOUT) && !(pfd.revents & (POLLERR | POLLHUP | POLLNVAL))) continue;
      if (rc == 0) {
        errno = ETIMEDOUT;
      } else if (rc > 0) {
        int soerr = 0;
        socklen_t solen = sizeof(soerr);
        if (getsockopt(raw->fd, SOL_SOCKET, SO_ERROR, &soerr, &solen) < 0 || soerr == 0)
          soerr = EPIPE;
        errno = soerr;
      }
    } else if (n == 0) {
      errno = EPIPE;
    }
    papplDeviceError(device, "RAW write failed after %zu of %zu bytes: %s", total, bytes, strerror(errno));
    return -1;
  }
  return (ssize_t)total;
}

static char helper_network_path[PATH_MAX] = "foo2zjs-network";
static char helper_usb_path[PATH_MAX] = "foo2zjs-usb";
static pappl_pr_driver_t drivers[] = {
  { "hp_m1132_zjs", "HP LaserJet Professional M1132 MFP (ZjStream)",
    "MFG:Hewlett-Packard;MDL:HP LaserJet Professional M1132 MFP;CMD:ZJS,HBS;", NULL }
};

static bool set_path(char *dst, size_t dstsize, const char *base, const char *suffix) {
  size_t blen, slen;
  if (!dst || dstsize == 0 || !base || !suffix) return false;
  blen = strlen(base);
  slen = strlen(suffix);
  if (blen >= dstsize || slen > dstsize - blen - 1) {
    dst[0] = '\0';
    return false;
  }
  memcpy(dst, base, blen);
  memcpy(dst + blen, suffix, slen + 1);
  return true;
}

static void resolve_helpers(const char *argv0) {
  const char *network_env = getenv("M1132_FOO2ZJS_NETWORK");
  const char *usb_env = getenv("M1132_FOO2ZJS_USB");
  bool have_network = false, have_usb = false;
  char exe[PATH_MAX], *slash;

  if (network_env && *network_env)
    have_network = set_path(helper_network_path, sizeof(helper_network_path), network_env, "");
  if (usb_env && *usb_env)
    have_usb = set_path(helper_usb_path, sizeof(helper_usb_path), usb_env, "");

  if (have_network && have_usb) return;
  if (!argv0 || !strchr(argv0, '/') || !realpath(argv0, exe)) return;
  if (!(slash = strrchr(exe, '/'))) return;
  *slash = '\0';
  if (!(slash = strrchr(exe, '/'))) return;
  *slash = '\0';

  if (!have_network)
    (void)set_path(helper_network_path, sizeof(helper_network_path), exe, "/Resources/bin/foo2zjs-network");
  if (!have_usb)
    (void)set_path(helper_usb_path, sizeof(helper_usb_path), exe, "/Resources/bin/foo2zjs-usb");
}

static const char *helper_for_job(const m1132_job_t *st) {
  return st && st->usb_transport ? helper_usb_path : helper_network_path;
}

static size_t drain_usb_device(pappl_device_t *device, int max_quiet_reads) {
  unsigned char buffer[4096];
  size_t total = 0;
  int quiet_reads = 0, attempts = 0;

  if (!device || max_quiet_reads < 1) return 0;
  while (attempts++ < 32 && total < 65536 && quiet_reads < max_quiet_reads) {
    ssize_t n = papplDeviceRead(device, buffer, sizeof(buffer));
    if (n > 0) {
      total += (size_t)n;
      quiet_reads = 0;
    } else if (n == 0) {
      quiet_reads++;
    } else {
      break;
    }
  }
  return total;
}

static bool usb_status_cb(pappl_printer_t *printer) {
  const char *device_uri = papplPrinterGetDeviceURI(printer);
  pappl_device_t *device;
  pappl_preason_t reasons;

  /* Network/print-server mode is intentionally status-silent. */
  if (!device_uri || strncmp(device_uri, "usb://", 6)) return true;

  device = papplPrinterOpenDevice(printer);
  if (!device) {
    papplPrinterSetReasons(printer, PAPPL_PREASON_OFFLINE, PAPPL_PREASON_DEVICE_STATUS);
    return false;
  }

  /* PAPPL's libusb backend issues the USB printer-class GET_PORT_STATUS request. */
  reasons = papplDeviceGetStatus(device);
  papplPrinterSetReasons(printer, reasons, PAPPL_PREASON_DEVICE_STATUS);
  /* Consume delayed USTATUS/TIMED replies whenever macOS asks for status. */
  (void)drain_usb_device(device, 1);
  papplPrinterCloseDevice(printer);
  return true;
}

static ssize_t pappl_write_adapter(void *ctx, const void *buffer, size_t bytes) {
  return papplDeviceWrite((pappl_device_t *)ctx, buffer, bytes);
}

static bool device_write_all(pappl_device_t *device, const unsigned char *buf, size_t len) {
  return m1132_write_all(device, pappl_write_adapter, buf, len);
}

// A Windows share accepts a complete document, not individual device writes.
// Only an opaque configuration id is persisted in PAPPL.
static bool smb_open(pappl_device_t *device, const char *uri, const char *name) {
  (void)name;
  if (strncmp(uri, SMB_PREFIX, sizeof(SMB_PREFIX)-1)) return false;
  const char *id = uri + sizeof(SMB_PREFIX)-1;
  if (!smb_valid_id(id)) return false;
  char *copy = strdup(id);
  if (!copy) return false;
  papplDeviceSetData(device, copy);
  return true;
}

static void smb_close(pappl_device_t *device) {
  free(papplDeviceGetData(device));
  papplDeviceSetData(device, NULL);
}

static ssize_t smb_no_stream(pappl_device_t *device, const void *buf, size_t bytes) {
  (void)device; (void)buf; (void)bytes;
  errno = ENOTSUP;
  return -1;
}

static bool smb_canceled(void *job) {
  return papplJobIsCanceled(job);
}

static bool is_smb_job(pappl_job_t *job) {
  pappl_printer_t *printer = papplJobGetPrinter(job);
  const char *uri = printer ? papplPrinterGetDeviceURI(printer) : NULL;
  return uri && !strncmp(uri, "m1132smb:", 9);
}

static bool submit_smb(pappl_job_t *job, pappl_device_t *device, const char *path) {
  smb_result_t result = smb_print(papplDeviceGetData(device), path, papplJobGetID(job),
                                  smb_canceled, job);
  if (result == SMB_OK) return true;
  if (result == SMB_CANCEL) {
    papplLogJob(job, PAPPL_LOGLEVEL_INFO, "SMB job canceled. Check the Windows queue.");
    return false;
  }
  const char *message = result == SMB_AUTH ? "Check Windows username and password in Setup." :
                        result == SMB_PROFILE_ERROR ? "Cannot load SMB profile. Run Setup again." :
                        result == SMB_TIMEOUT ? "SMB timed out. Check Windows queue before retrying." :
                        "Check Windows printer share, connectivity and print permissions.";
  papplLogJob(job, PAPPL_LOGLEVEL_ERROR, "SMB: %s", message);
  return false;
}

static bool raw_print(pappl_job_t *job, pappl_pr_options_t *options, pappl_device_t *device) {
  int fd;
  ssize_t n;
  unsigned char buf[65536];
  (void)options;
  if (is_smb_job(job)) {
    papplJobSetImpressions(job, 1);
    if (!submit_smb(job, device, papplJobGetFilename(job))) return false;
    papplJobSetImpressionsCompleted(job, 1);
    return true;
  }
  if ((fd = open(papplJobGetFilename(job), O_RDONLY)) < 0) {
    papplLogJob(job, PAPPL_LOGLEVEL_ERROR, "Unable to open raw job file: %s", strerror(errno));
    return false;
  }
  struct stat info;
  if (fstat(fd, &info) || info.st_size <= 0) { close(fd); return false; }
  papplJobSetImpressions(job, 1);
  off_t sent = 0;
  while ((n = read(fd, buf, sizeof(buf))) > 0) {
    sent += n;
    if (papplJobIsCanceled(job)) {
      close(fd);
      papplLogJob(job, PAPPL_LOGLEVEL_INFO, "Raw job canceled before delivery completed.");
      return false;
    }
    if (!device_write_all(device, buf, (size_t)n)) { close(fd); return false; }
  }
  if (close(fd) < 0 && n == 0) n = -1;
  if (n == 0 && sent != info.st_size) { errno = EIO; n = -1; }
  if (n < 0) {
    papplLogJob(job, PAPPL_LOGLEVEL_ERROR, "Unable to read raw job file: %s", strerror(errno));
    return false;
  }
  papplDeviceFlush(device);
  papplJobSetImpressionsCompleted(job, 1);
  return true;
}


static bool rstartjob(pappl_job_t *job, pappl_pr_options_t *options, pappl_device_t *device) {
  m1132_job_t *st = calloc(1, sizeof(*st));
  pappl_printer_t *printer;
  const char *device_uri;
  (void)options; (void)device;
  if (!st) return false;
  st->zjs_fd = -1;
  st->encoder_fd = -1;
  st->encoder_pid = -1;
  st->encoder_ok = true;
  printer = papplJobGetPrinter(job);
  device_uri = printer ? papplPrinterGetDeviceURI(printer) : NULL;
  st->usb_transport = device_uri && !strncmp(device_uri, "usb://", 6);
  papplLogJob(job, PAPPL_LOGLEVEL_INFO, "M1132 transport mode: %s",
              st->usb_transport ? "USB direct (bidirectional status enabled)" :
              is_smb_job(job) ? "Windows SMB" : "RAW print server (write-only)");
  papplJobSetData(job, st);
  return true;
}

static void close_extra_child_fds(int maxfd) {
  int fd;
  for (fd = 3; fd < maxfd; fd++) close(fd);
}

static bool start_encoder(pappl_job_t *job, pappl_pr_options_t *options, m1132_job_t *st) {
  (void)job;
  int inpipe[2], outfd;
  char geom[64];
  char *args[28];
  const char *helper;
  int ac = 0, child_maxfd;

  helper = helper_for_job(st);
  if (!helper || !strchr(helper, '/')) {
    papplLogJob(job, PAPPL_LOGLEVEL_ERROR, "foo2zjs helper path must be absolute: %s", helper ? helper : "(null)");
    return false;
  }
  child_maxfd = (int)sysconf(_SC_OPEN_MAX);
  if (child_maxfd < 3 || child_maxfd > 65536) child_maxfd = 65536;
  snprintf(st->paper, sizeof(st->paper), "%s", m1132_paper_arg(options->media.size_name));
  snprintf(st->source, sizeof(st->source), "%s", m1132_source_arg(options->media.source));
  snprintf(st->media_type, sizeof(st->media_type), "%s", m1132_type_arg(options->media.type));
  snprintf(st->density, sizeof(st->density), "%d", m1132_density_from_darkness(options->darkness_configured, options->print_darkness));
  st->draft = options->print_quality == IPP_QUALITY_DRAFT;
  snprintf(geom, sizeof(geom), "%ux%u", st->width, st->height);

  snprintf(st->zjs_path, sizeof(st->zjs_path), "/tmp/hp-m1132-zjs-%ld-XXXXXX", (long)getpid());
  if ((outfd = mkstemp(st->zjs_path)) < 0) return false;
  if (pipe(inpipe) < 0) {
    close(outfd);
    unlink(st->zjs_path);
    st->zjs_path[0] = '\0';
    return false;
  }

  args[ac++] = (char *)helper;
  args[ac++] = "-z"; args[ac++] = "2";
  args[ac++] = "-P";
  args[ac++] = "-L"; args[ac++] = "0";
  args[ac++] = "-r"; args[ac++] = "1200x600";
  args[ac++] = "-g"; args[ac++] = geom;
  args[ac++] = "-p"; args[ac++] = st->paper;
  args[ac++] = "-s"; args[ac++] = st->source;
  args[ac++] = "-m"; args[ac++] = st->media_type;
  args[ac++] = "-T"; args[ac++] = st->density;
  args[ac++] = "-n"; args[ac++] = "1";
  if (st->draft) args[ac++] = "-t";
  args[ac] = NULL;

  st->encoder_pid = fork();
  if (st->encoder_pid < 0) {
    close(outfd); close(inpipe[0]); close(inpipe[1]); unlink(st->zjs_path); st->zjs_path[0] = '\0';
    return false;
  }
  if (st->encoder_pid == 0) {
    dup2(inpipe[0], STDIN_FILENO);
    dup2(outfd, STDOUT_FILENO);
    close(inpipe[0]); close(inpipe[1]); close(outfd);
    /* Do not leak PAPPL listener/device descriptors into foo2zjs. */
    close_extra_child_fds(child_maxfd);
    execv(helper, args);
    _exit(127);
  }
  close(inpipe[0]); close(outfd);
  {
    int flags = fcntl(inpipe[1], F_GETFL, 0);
    if (flags < 0 || fcntl(inpipe[1], F_SETFL, flags | O_NONBLOCK) < 0) {
      close(inpipe[1]); kill(st->encoder_pid, SIGTERM); waitpid(st->encoder_pid, NULL, 0);
      unlink(st->zjs_path); st->zjs_path[0] = '\0'; st->encoder_pid = -1;
      return false;
    }
  }
  st->encoder_fd = inpipe[1];
  st->encoder_started = true;
  return true;
}

static bool encoder_write_all(pappl_job_t *job, m1132_job_t *st, const void *buffer, size_t bytes) {
  const unsigned char *ptr = (const unsigned char *)buffer;
  size_t total = 0;
  if (!st || st->encoder_fd < 0) { errno = EBADF; return false; }

  while (total < bytes) {
    ssize_t n;
    if (papplJobIsCanceled(job)) { errno = ECANCELED; return false; }
    n = write(st->encoder_fd, ptr + total, bytes - total);
    if (n > 0) { total += (size_t)n; continue; }
    if (n < 0 && errno == EINTR) continue;
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
      struct pollfd pfd = { st->encoder_fd, POLLOUT, 0 };
      int rc;
      do { rc = poll(&pfd, 1, 10000); } while (rc < 0 && errno == EINTR);
      if (rc > 0 && (pfd.revents & POLLOUT) && !(pfd.revents & (POLLERR | POLLHUP | POLLNVAL))) continue;
      if (rc == 0) errno = ETIMEDOUT;
      else if (rc > 0) errno = EPIPE;
    } else if (n == 0) {
      errno = EPIPE;
    }
    papplLogJob(job, PAPPL_LOGLEVEL_ERROR, "foo2zjs input stalled after %zu of %zu bytes: %s", total, bytes, strerror(errno));
    return false;
  }
  return true;
}

static bool rstartpage(pappl_job_t *job, pappl_pr_options_t *options, pappl_device_t *device, unsigned page) {
  m1132_job_t *st = (m1132_job_t *)papplJobGetData(job);
  cups_page_header_t *h = &options->header;
  (void)device; (void)page;
  if (!st || h->cupsBitsPerPixel != 1 || h->cupsColorSpace != CUPS_CSPACE_K ||
      h->cupsBytesPerLine < (h->cupsWidth + 7u) / 8u) {
    papplLogJob(job, PAPPL_LOGLEVEL_ERROR, "M1132 requires valid 1-bit DeviceK raster.");
    return false;
  }
  if (!st->encoder_started) {
    st->width = h->cupsWidth;
    st->height = h->cupsHeight;
    st->row_bytes = (st->width + 7u) / 8u;
    if (!start_encoder(job, options, st)) {
      papplLogJob(job, PAPPL_LOGLEVEL_ERROR, "Unable to start bundled foo2zjs encoder.");
      return false;
    }
  } else if (st->width != h->cupsWidth || st->height != h->cupsHeight) {
    papplLogJob(job, PAPPL_LOGLEVEL_ERROR, "Mixed page dimensions are not supported in this driver.");
    st->encoder_ok = false;
    return false;
  }
  st->rows = 0;
  {
    char header[64];
    int hlen = snprintf(header, sizeof(header), "P4\n%u %u\n", st->width, st->height);
    if (hlen <= 0 || (size_t)hlen >= sizeof(header) || !encoder_write_all(job, st, header, (size_t)hlen)) {
      st->encoder_ok = false;
      return false;
    }
  }
  return true;
}

static bool rwriteline(pappl_job_t *job, pappl_pr_options_t *options, pappl_device_t *device,
                       unsigned y, const unsigned char *pixels) {
  m1132_job_t *st = (m1132_job_t *)papplJobGetData(job);
  unsigned rem;
  (void)options; (void)device; (void)y;
  if (!st || !st->encoder_ok || st->encoder_fd < 0) return false;
  rem = st->width & 7u;
  if (!rem) {
    if (!encoder_write_all(job, st, pixels, st->row_bytes)) { st->encoder_ok = false; return false; }
  } else {
    unsigned char last = pixels[st->row_bytes - 1] & (unsigned char)(0xffu << (8u - rem));
    if (st->row_bytes > 1 && !encoder_write_all(job, st, pixels, st->row_bytes - 1)) { st->encoder_ok = false; return false; }
    if (!encoder_write_all(job, st, &last, 1)) { st->encoder_ok = false; return false; }
  }
  st->rows++;
  return true;
}

static bool rendpage(pappl_job_t *job, pappl_pr_options_t *options, pappl_device_t *device, unsigned page) {
  m1132_job_t *st = (m1132_job_t *)papplJobGetData(job);
  (void)options; (void)device; (void)page;
  if (!st || st->rows != st->height) {
    if (st) st->encoder_ok = false;
    papplLogJob(job, PAPPL_LOGLEVEL_ERROR, "Raster page is incomplete.");
    return false;
  }
  st->pages++;
  return true;
}

static bool send_zjs(pappl_job_t *job, pappl_device_t *device, m1132_job_t *st) {
  unsigned char buf[65536];
  ssize_t n;
  int fd = open(st->zjs_path, O_RDONLY);
  if (fd < 0) return false;
  struct stat info;
  if (fstat(fd, &info) || info.st_size <= 0) { close(fd); return false; }
  off_t sent = 0;
  while ((n = read(fd, buf, sizeof(buf))) > 0) {
    sent += n;
    if (papplJobIsCanceled(job)) {
      close(fd);
      errno = ECANCELED;
      papplLogJob(job, PAPPL_LOGLEVEL_INFO, "Canceled job stopped during physical delivery.");
      return false;
    }
    if (!device_write_all(device, buf, (size_t)n)) { close(fd); return false; }
  }
  if (close(fd) < 0 && n == 0) n = -1;
  if (n == 0 && sent != info.st_size) { errno = EIO; n = -1; }
  if (n < 0) return false;
  papplDeviceFlush(device);
  return true;
}

static bool wait_encoder(pid_t pid, int timeout_seconds, int *status) {
  int ticks = timeout_seconds * 10;
  while (ticks-- > 0) {
    pid_t r = waitpid(pid, status, WNOHANG);
    if (r < 0 && errno == EINTR) continue;
    if (r == pid) return true;
    if (r < 0) return false;
    usleep(100000);
  }
  kill(pid, SIGTERM);
  usleep(200000);
  if (waitpid(pid, status, WNOHANG) == pid) return false;
  kill(pid, SIGKILL);
  while (waitpid(pid, status, 0) < 0 && errno == EINTR) {}
  return false;
}

static void drain_usb_backchannel(pappl_job_t *job, pappl_device_t *device) {
  size_t total = drain_usb_device(device, 2);
  if (total > 0)
    papplLogJob(job, PAPPL_LOGLEVEL_DEBUG, "Drained %zu bytes of USB PJL backchannel status.", total);
}

static bool rendjob(pappl_job_t *job, pappl_pr_options_t *options, pappl_device_t *device) {
  m1132_job_t *st = (m1132_job_t *)papplJobGetData(job);
  bool ok = true;
  bool canceled;
  int status = 0;
  (void)options;
  if (!st) return false;

  canceled = papplJobIsCanceled(job);

  if (st->encoder_fd >= 0) {
    if (close(st->encoder_fd) < 0) st->encoder_ok = false;
    st->encoder_fd = -1;
  }

  if (st->encoder_pid > 0) {
    if (canceled) {
      (void)wait_encoder(st->encoder_pid, 0, &status); /* terminate promptly */
      st->encoder_ok = false;
    } else if (!wait_encoder(st->encoder_pid, 30, &status) || !WIFEXITED(status) || WEXITSTATUS(status) != 0) {
      st->encoder_ok = false;
    }
    st->encoder_pid = -1;
  }

  if (canceled || !st->encoder_started || !st->encoder_ok || st->pages == 0) ok = false;
  bool smb = is_smb_job(job);
  if (ok) papplLogJob(job, PAPPL_LOGLEVEL_INFO, "M1132 encoded pages=%u, copies per page=1", st->pages);
  if (ok) ok = smb ? submit_smb(job, device, st->zjs_path) : send_zjs(job, device, st);
  if (ok && st->usb_transport) drain_usb_backchannel(job, device);

  {
    bool was_usb = st->usb_transport;
    if (st->zjs_path[0]) unlink(st->zjs_path);
    free(st);
    papplJobSetData(job, NULL);
    if (canceled)
      papplLogJob(job, PAPPL_LOGLEVEL_INFO, "Canceled ZjStream job discarded; no further %s delivery attempted.",
                  was_usb ? "USB" : smb ? "SMB" : "RAW");
    else if (!ok)
      papplLogJob(job, PAPPL_LOGLEVEL_ERROR, "ZjStream job failed before or during %s delivery.",
                  was_usb ? "USB" : smb ? "SMB" : "RAW");
  }
  return ok;
}

static bool driver_cb(pappl_system_t *system, const char *driver_name, const char *device_uri,
                      const char *device_id, pappl_pr_driver_data_t *d, ipp_t **attrs, void *data) {
  static const char *media[] = {
    "iso_a4_210x297mm", "iso_a5_148x210mm", "iso_a6_105x148mm", "iso_b5_176x250mm",
    "na_letter_8.5x11in", "na_legal_8.5x14in", "na_executive_7.25x10.5in",
    "iso_dl_110x220mm", "iso_c5_162x229mm", "na_number-10_4.125x9.5in",
    "na_monarch_3.875x7.5in"
  };
  static const unsigned char blue_noise[16][16] = {
    {111,49,142,162,113,195,71,177,201,50,151,94,66,37,85,252},
    {25,99,239,222,32,250,148,19,38,106,220,170,194,138,13,167},
    {125,178,79,15,65,173,123,87,213,131,247,23,116,54,229,212},
    {41,202,152,132,189,104,53,236,161,62,1,181,77,241,147,68},
    {2,244,56,91,230,5,204,28,187,101,144,206,33,92,190,107},
    {223,164,114,36,214,156,139,70,245,84,226,48,126,158,17,135},
    {83,196,21,254,76,45,179,115,12,40,169,105,253,176,211,59},
    {100,180,145,122,172,97,235,129,215,149,199,8,72,26,238,44},
    {232,31,69,11,205,58,18,193,88,60,112,221,140,86,120,153},
    {208,130,243,160,224,110,34,248,165,24,234,184,52,198,171,6},
    {108,188,51,89,137,186,154,78,47,134,98,157,35,249,95,63},
    {16,75,219,39,0,67,228,121,197,240,3,74,127,20,227,143},
    {246,175,119,200,251,103,146,14,209,174,109,218,192,82,203,163},
    {29,93,150,22,166,182,55,30,90,64,42,141,168,57,117,46},
    {216,233,61,128,81,237,217,118,159,255,185,27,242,102,4,133},
    {73,191,9,210,43,96,7,136,231,80,10,124,225,207,155,183}
  };
  int x, y;
  (void)system; (void)device_id; (void)attrs; (void)data;
  if (strcmp(driver_name, "hp_m1132_zjs")) return false;
  for (y = 0; y < 16; y++) for (x = 0; x < 16; x++) {
    d->gdither[y][x] = blue_noise[y][x];
    d->pdither[y][x] = blue_noise[y][x];
  }

  d->printfile_cb = raw_print;
  d->rstartjob_cb = rstartjob;
  d->rstartpage_cb = rstartpage;
  d->rwriteline_cb = rwriteline;
  d->rendpage_cb = rendpage;
  d->rendjob_cb = rendjob;
  d->status_cb = (device_uri && !strncmp(device_uri, "usb://", 6)) ? usb_status_cb : NULL;
  d->has_supplies = false;
  d->format = "application/vnd.hp-zjs";
  papplCopyString(d->make_and_model, "HP LaserJet Professional M1132 MFP", sizeof(d->make_and_model));
  d->ppm = 18;
  d->num_resolution = 1;
  d->x_resolution[0] = d->x_default = 1200;
  d->y_resolution[0] = d->y_default = 600;
  d->raster_types = PAPPL_PWG_RASTER_TYPE_BLACK_1;
  d->force_raster_type = PAPPL_PWG_RASTER_TYPE_BLACK_1;
  d->color_supported = PAPPL_COLOR_MODE_MONOCHROME;
  d->color_default = PAPPL_COLOR_MODE_MONOCHROME;
  d->quality_default = IPP_QUALITY_NORMAL;
  d->scaling_default = PAPPL_SCALING_AUTO;
  d->orient_default = IPP_ORIENT_NONE;
  d->sides_supported = PAPPL_SIDES_ONE_SIDED;
  d->sides_default = PAPPL_SIDES_ONE_SIDED;
  d->num_media = (int)(sizeof(media) / sizeof(media[0]));
  memcpy(d->media, media, sizeof(media));
  d->left_right = 400;
  d->bottom_top = 400;

  /* PAPPL validates these defaults while creating the queue, before any
   * command-line -o media=... settings can be applied. */
  papplCopyString(d->media_default.size_name, "iso_a4_210x297mm", sizeof(d->media_default.size_name));
  d->media_default.size_width = 21000;
  d->media_default.size_length = 29700;
  d->media_default.left_margin = d->media_default.right_margin = d->left_right;
  d->media_default.bottom_margin = d->media_default.top_margin = d->bottom_top;
  papplCopyString(d->media_default.source, "auto", sizeof(d->media_default.source));
  papplCopyString(d->media_default.type, "stationery", sizeof(d->media_default.type));

  d->num_source = 4;
  d->source[0] = "auto"; d->source[1] = "main"; d->source[2] = "manual"; d->source[3] = "envelope";
  d->num_type = 7;
  d->type[0] = "stationery"; d->type[1] = "stationery-letterhead"; d->type[2] = "cardstock";
  d->type[3] = "labels"; d->type[4] = "envelope"; d->type[5] = "transparency"; d->type[6] = "stationery-recycled";

  /* PAPPL 1.4 validates exactly num_source media_ready entries when the
   * driver is installed. Fill every supported source with a valid default
   * collection; otherwise empty entries fail driver validation. */
  for (x = 0; x < d->num_source; x++) {
    d->media_ready[x] = d->media_default;
    papplCopyString(d->media_ready[x].source, d->source[x], sizeof(d->media_ready[x].source));
  }

  check_during_add(device_uri);
  d->darkness_supported = 50;
  d->darkness_default = 0;
  d->darkness_configured = 50;
  return true;
}

int main(int argc, char *argv[]) {
  if (argc == 4 && !strcmp(argv[1], "--check-smb")) {
    char uri[1120];
    return smb_make_uri(uri, sizeof(uri), argv[2], argv[3]) ? 0 : 64;
  }
  if (argc == 3 && !strcmp(argv[1], "--check-raw")) {
    char host[256];
    int port;
    return m1132_parse_raw_uri(argv[2], host, sizeof(host), &port) ? 0 : 64;
  }
  serving = argc == 2 && !strcmp(argv[1], "server");
  signal(SIGPIPE, SIG_IGN);
  if (argc > 1 && (!strcmp(argv[1], "--smb-save") || !strcmp(argv[1], "--smb-remove")))
    return smb_profile_command(argc, argv);
  resolve_helpers(argv[0]);
  papplDeviceAddScheme2("m1132smb", PAPPL_DEVTYPE_CUSTOM_NETWORK,
    NULL, smb_open, smb_close, NULL, smb_no_stream, NULL, NULL, NULL);
  papplDeviceAddScheme2("m1132raw", PAPPL_DEVTYPE_CUSTOM_NETWORK,
    NULL, m1132_raw_open, m1132_raw_close, NULL, m1132_raw_write, NULL, NULL, NULL);
  return papplMainloop(argc, argv, VERSION,
    "HP M1132 Driver. PAPPL frontend, native raster to ZjStream backend.",
    (int)(sizeof(drivers) / sizeof(drivers[0])), drivers, NULL, driver_cb,
    NULL, NULL, NULL, NULL, NULL);
}
