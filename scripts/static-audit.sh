#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/src/hp_m1132_printer_app.c"
BUILD="$ROOT/scripts/build-macos.sh"
PLIST="$ROOT/macos/com.alessia.hp-m1132-printer-app.plist"
CONF="$ROOT/macos/hp-m1132-printer-app.conf"
SETUP="$ROOT/macos/Setup.applescript"
POST="$ROOT/macos/pkg-scripts/postinstall"
DIAG="$ROOT/macos/Diagnostics.command"
CONFIGURE="$ROOT/macos/configure-printer.sh"

printf '%s\n' '==> Unit/API tests'
make -C "$ROOT" clean test
"$ROOT/scripts/deep-audit.sh"

printf '%s\n' '==> Shell/plist syntax'
for file in "$BUILD" "$ROOT/scripts/static-audit.sh" "$ROOT/scripts/deep-audit.sh" \
  "$ROOT/Build and Install.command" "$ROOT/macos/Uninstall.command" "$DIAG" "$CONFIGURE" "$ROOT/tests/test_setup_source.sh"; do
  bash -n "$file"
done
/bin/sh -n "$POST"
python3 - "$PLIST" <<'PY'
import plistlib,sys
plistlib.load(open(sys.argv[1],'rb'))
PY

printf '%s\n' '==> RAW transport remains strictly one-way'
grep -Fq 'papplDeviceAddScheme2("m1132raw"' "$SRC"
grep -Fq 'NULL, m1132_raw_open, m1132_raw_close, NULL, m1132_raw_write, NULL, NULL, NULL' "$SRC"
! grep -Fq 'socket://' "$SRC"
python3 - "$SRC" <<'PY'
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text()
if s.count('papplDeviceRead(') != 1:
    raise SystemExit('expected exactly one USB-only papplDeviceRead call')
start=s.index('static size_t drain_usb_device(')
end=s.index('\nstatic bool usb_status_cb(', start)
if 'papplDeviceRead(' not in s[start:end]:
    raise SystemExit('papplDeviceRead escaped the USB-only drain helper')
if 'if (ok && st->usb_transport) drain_usb_backchannel(job, device);' not in s:
    raise SystemExit('USB backchannel drain is not transport-gated')
PY

printf '%s\n' '==> Cancellation cannot deliver a completed ZjStream'
grep -Fq 'if (papplJobIsCanceled(job))' "$SRC"
grep -Fq 'canceled = papplJobIsCanceled(job);' "$SRC"
grep -Fq 'if (canceled || !st->encoder_started || !st->encoder_ok || st->pages == 0) ok = false;' "$SRC"
grep -Fq 'Canceled job stopped during physical delivery.' "$SRC"

printf '%s\n' '==> USB mode keeps status but has bounded I/O'
grep -Fq 'usb_status_cb' "$SRC"
grep -Fq 'papplDeviceGetStatus(device)' "$SRC"
grep -Fq 'd->status_cb = (device_uri && !strncmp(device_uri, "usb://", 6)) ? usb_status_cb : NULL;' "$SRC"
grep -Fq 'drain_usb_backchannel' "$SRC"
grep -Fq '150)) < 0)' "$BUILD"
grep -Fq 'LIBUSB_ERROR_TIMEOUT' "$BUILD"
grep -Fq '&icount, 10000)) < 0)' "$BUILD"
grep -Fq '&port_status, 1, 1000)) < 0)' "$BUILD"
grep -Fq 'status |= PAPPL_PREASON_OFFLINE;' "$BUILD"
grep -Fq '(void)drain_usb_device(device, 1);' "$SRC"

printf '%s\n' '==> Driver defaults are self-validating'
grep -Fq 'd->media_default.size_name' "$SRC"
grep -Fq '"iso_a4_210x297mm"' "$SRC"
grep -Fq 'd->media_default.size_width = 21000;' "$SRC"
grep -Fq 'd->media_default.size_length = 29700;' "$SRC"
grep -Fq 'for (x = 0; x < d->num_source; x++)' "$SRC"
grep -Fq 'd->media_ready[x] = d->media_default;' "$SRC"
grep -Fq 'papplCopyString(d->media_ready[x].source, d->source[x]' "$SRC"

printf '%s\n' '==> PAPPL auto-add is disabled'
grep -Fq '(int)(sizeof(drivers) / sizeof(drivers[0])), drivers, NULL, driver_cb,' "$SRC"
if grep -Eq 'static const char \*autoadd|static .*autoadd\(' "$SRC"; then
  echo 'ERROR: auto-add callback returned; USB can be duplicated before Setup.' >&2
  exit 1
fi

printf '%s\n' '==> Setup reconfiguration is transactional'
grep -Fq 'hp-m1132-configure' "$SETUP"
grep -Fq 'STATE.rollback.$$' "$CONFIGURE"
grep -Fq 'recover_interrupted_transaction' "$CONFIGURE"
grep -Fq 'restore_snapshot' "$CONFIGURE"
grep -Fq 'assert_idle' "$CONFIGURE"
grep -Fq 'cupsdisable' "$CONFIGURE"
grep -Fq 'release_cups_gate' "$CONFIGURE"
grep -Fq '$BIN" delete -d "$PRINTER"' "$CONFIGURE" || grep -Fq '"$BIN" delete -d "$PRINTER"' "$CONFIGURE"
grep -Fq 'add_physical_queue' "$CONFIGURE"
if grep -Fq 'PYMOD' "$BUILD"; then
  echo 'ERROR: obsolete PAPPL hot-swap patch returned to the build.' >&2
  exit 1
fi

printf '%s\n' '==> Asymmetric 1200x600 cannot be advertised as URF 1200x1200'
grep -Fq 'PYURF' "$BUILD"
grep -Fq 'urf_supported = data->num_resolution > 0;' "$BUILD"
grep -Fq 'data->x_resolution[i] != data->y_resolution[i]' "$BUILD"
grep -Fq 'preferred = urf_supported ? "image/urf" : "image/pwg-raster"' "$BUILD"
grep -Fq 'if (urf_supported)' "$BUILD"

printf '%s\n' '==> Root PAPPL state is persistent and migration-aware'
grep -Fq -- '--with-papplstatedir="/Library/Application Support/HP-M1132-Printer-App"' "$BUILD"
grep -Fq 'STATE_DIR="$BASE/lib"' "$POST"
grep -Fq 'STATE="$STATE_DIR/hp-m1132-printer-app.state"' "$POST"
grep -Fq '/tmp/hp-m1132-printer-app0.state' "$POST"
grep -Fq '[ ! -L "$old" ]' "$POST"
grep -Fq "stat -f '%Su'" "$POST"
grep -Fq 'chown root:wheel "/Library/LaunchDaemons/$LABEL.plist"' "$POST"
grep -Fq 'chmod 644 "/Library/LaunchDaemons/$LABEL.plist"' "$POST"
grep -Fq 'lib/hp-m1132-printer-app.state' "$DIAG"
grep -Fq 'spool-directory=/Library/Application Support/HP-M1132-Printer-App/spool' "$CONF"
grep -Fq '<key>XDG_CONFIG_HOME</key>' "$PLIST"

printf '%s\n' '==> Child encoder cannot inherit PAPPL device/listener fds'
grep -Fq 'close_extra_child_fds(child_maxfd);' "$SRC"

printf '%s\n' '==> Build separates USB/network encoders and pins dependencies'
grep -Fq 'PAPPL_VER=1.4.12' "$BUILD"
grep -Fq 'PAPPL_SHA=1684c4e06446e9f7d93a39729fa0ba56f07a4007560080fdad7d0e2076a3615f' "$BUILD"
grep -Fq 'LIBCUPS_VER=3.0.2' "$BUILD"
grep -Fq 'LIBUSB_VER=1.0.30' "$BUILD"
grep -Fq 'LIBUSB_SHA=fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf' "$BUILD"
grep -Fq 'OPENSSL_VER=3.6.4' "$BUILD"
grep -Fq 'OPENSSL_SHA=9bffaa1ad1e07b354c21bd3324ec02fa15579f45a7d0494b3e74bc449b7333ef' "$BUILD"
grep -Fq -- '--disable-dbus' "$BUILD"
grep -Fq 'darwin64-arm64-cc no-shared no-tests' "$BUILD"
grep -Fq '5a408214e8b752d62a7ca2905b8d6525c2aabb5976ded8222c1f8074cae7fdf1' "$BUILD"
grep -Fq -- '--enable-static --disable-shared' "$BUILD"
grep -Fq -- '--enable-libusb' "$BUILD"
grep -Fq 'foo2zjs-usb' "$BUILD"
grep -Fq 'foo2zjs-network' "$BUILD"
grep -Fq 'USB foo2zjs lost its expected PJL backchannel requests' "$BUILD"
grep -Fq 'network foo2zjs still contains PJL backchannel requests' "$BUILD"

printf '%s\n' '==> Static PAPPL link includes private dependencies'
grep -Fq '$(PKG_CONFIG) --static --libs pappl' "$ROOT/Makefile"
grep -Fq -- '--disable-libpam' "$BUILD"

printf '%s\n' '==> Package/build version has one source of truth'
grep -Fq 'VERSION="$(tr -d' "$BUILD"
grep -Fq 'PKG_VERSION="${VERSION%%-*}"' "$BUILD"
grep -Fq -- '--version "$PKG_VERSION"' "$BUILD"
grep -Fq 'VERSION="$(tr -d' "$ROOT/Build and Install.command"

printf '%s\n' '==> launchd restart storms are throttled'
python3 - "$PLIST" <<'PY'
import plistlib,sys
p=plistlib.load(open(sys.argv[1],'rb'))
assert p.get('ThrottleInterval') == 10
assert p.get('RunAtLoad') is True
assert p.get('KeepAlive') is True
assert p.get('Umask') == 0o077
PY

printf '%s\n' '==> No dead ipptransform runtime payload'
if grep -Eq 'cp .*ipptransform|STAGE/bin/ipptransform|codesign .*ipptransform' "$BUILD"; then
  echo 'ERROR: package must not carry an unregistered ipptransform helper.' >&2
  exit 1
fi

printf '%s\n' '==> Mach-O bundling fails closed'
grep -Fq 'unresolved non-system Mach-O dependency' "$ROOT/scripts/bundle-dylibs.py"

printf '%s\n' 'static audit: ok'
