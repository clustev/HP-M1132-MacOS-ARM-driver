#!/bin/bash
set -euo pipefail
export COPYFILE_DISABLE=1

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/.build"
DEPS="$WORK/deps"
OUT="$ROOT/dist"
PAPPL_VER=1.4.12
LIBCUPS_VER=3.0.2
LIBUSB_VER=1.0.30
OPENSSL_VER=3.6.4
PAPPL_SHA=1684c4e06446e9f7d93a39729fa0ba56f07a4007560080fdad7d0e2076a3615f
LIBCUPS_SHA=80df9125c6af777b0275568e5c4a33e1ffaedf50969a4cef6f9195006ca23c34
LIBUSB_SHA=fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf
OPENSSL_SHA=9bffaa1ad1e07b354c21bd3324ec02fa15579f45a7d0494b3e74bc449b7333ef
FOO_SHA=5a408214e8b752d62a7ca2905b8d6525c2aabb5976ded8222c1f8074cae7fdf1
VERSION="$(tr -d '\r\n' < "$ROOT/VERSION")"
PKG_VERSION="${VERSION%%-*}"

[[ "$(uname -s)" == Darwin ]] || { echo "This builder must run on macOS."; exit 1; }
command -v xcrun >/dev/null || { echo "Install Xcode Command Line Tools: xcode-select --install"; exit 1; }
command -v clang >/dev/null || { echo "Xcode Command Line Tools are incomplete (clang missing)."; exit 1; }
command -v brew >/dev/null || { echo "Homebrew is required for build dependencies."; exit 1; }
export MACOSX_DEPLOYMENT_TARGET=13.0

mkdir -p "$WORK/src" "$DEPS" "$OUT"
brew list pkgconf >/dev/null 2>&1 || brew install pkgconf

# Run the portable release gate after the local build tools are guaranteed.
CC=clang "$ROOT/scripts/static-audit.sh"

fetch() {
  local url="$1" out="$2" sha="$3"
  [[ -f "$out" ]] || curl -fL --retry 3 --retry-delay 2 -o "$out" "$url"
  echo "$sha  $out" | shasum -a 256 -c -
}

fetch "https://github.com/OpenPrinting/libcups/releases/download/v${LIBCUPS_VER}/libcups-${LIBCUPS_VER}-source.tar.gz" \
  "$WORK/libcups.tgz" "$LIBCUPS_SHA"
fetch "https://github.com/michaelrsweet/pappl/releases/download/v${PAPPL_VER}/pappl-${PAPPL_VER}.tar.gz" \
  "$WORK/pappl.tgz" "$PAPPL_SHA"
fetch "https://github.com/libusb/libusb/releases/download/v${LIBUSB_VER}/libusb-${LIBUSB_VER}.tar.bz2" \
  "$WORK/libusb.tbz2" "$LIBUSB_SHA"
fetch "https://github.com/openssl/openssl/releases/download/openssl-${OPENSSL_VER}/openssl-${OPENSSL_VER}.tar.gz" \
  "$WORK/openssl.tgz" "$OPENSSL_SHA"
fetch "https://github.com/PavlentijKr/hp-m1132-macos/releases/download/v1.0.0/foo2zjs-src-6e6f083b235b.tar.gz" \
  "$WORK/foo2zjs.tgz" "$FOO_SHA"

rm -rf "$WORK/src/libcups" "$WORK/src/pappl" "$WORK/src/libusb" "$WORK/src/openssl" "$WORK/src/foo2zjs-usb" "$WORK/src/foo2zjs-network" "$DEPS"
mkdir -p "$WORK/src/libcups" "$WORK/src/pappl" "$WORK/src/libusb" "$WORK/src/openssl" "$WORK/src/foo2zjs-usb" "$WORK/src/foo2zjs-network" "$DEPS"
tar -xzf "$WORK/libcups.tgz" --strip-components=1 -C "$WORK/src/libcups"
tar -xjf "$WORK/libusb.tbz2" --strip-components=1 -C "$WORK/src/libusb"
tar -xzf "$WORK/openssl.tgz" --strip-components=1 -C "$WORK/src/openssl"
tar -xzf "$WORK/pappl.tgz" --strip-components=1 -C "$WORK/src/pappl"
python3 "$ROOT/scripts/patch-device.py" "$WORK/src/pappl/pappl/device.c"

# USB direct deliberately keeps PJL USTATUS enabled, so we must consume its
# bulk-IN replies without blocking the Printer Application for 10 seconds when
# the printer has nothing to say. Patch only the USB read callback: a normal
# 150ms timeout becomes a quiet 0-byte read, all real USB errors stay errors.
python3 - "$WORK/src/pappl/pappl/device-usb.c" <<'PYUSB'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()
old = '''  if ((error = libusb_bulk_transfer(usb->handle, (unsigned char)usb->read_endp, buffer, (int)bytes, &icount, 10000)) < 0)
  {
    papplDeviceError(device, "Unable to read from USB port: %s",  libusb_strerror((enum libusb_error)error));
    return (-1);
  }
  else
    return ((ssize_t)icount);'''
new = '''  if ((error = libusb_bulk_transfer(usb->handle, (unsigned char)usb->read_endp, buffer, (int)bytes, &icount, 150)) < 0)
  {
    if (error == LIBUSB_ERROR_TIMEOUT)
      return (0);

    papplDeviceError(device, "Unable to read from USB port: %s",  libusb_strerror((enum libusb_error)error));
    return (-1);
  }
  else
    return ((ssize_t)icount);'''
if s.count(old) != 1:
    raise SystemExit("PAPPL USB read block changed upstream; refusing unsafe patch")
s = s.replace(old, new)

old_write = '''  if ((error = libusb_bulk_transfer(usb->handle, (unsigned char)usb->write_endp, (unsigned char *)buffer, (int)bytes, &icount, 0)) < 0)'''
new_write = '''  if ((error = libusb_bulk_transfer(usb->handle, (unsigned char)usb->write_endp, (unsigned char *)buffer, (int)bytes, &icount, 10000)) < 0)'''
if s.count(old_write) != 1:
    raise SystemExit("PAPPL USB write block changed upstream; refusing unsafe patch")
s = s.replace(old_write, new_write)

old_status = '''&port_status, 1, 0)) < 0)'''
new_status = '''&port_status, 1, 1000)) < 0)'''
if s.count(old_status) != 1:
    raise SystemExit("PAPPL USB status timeout block changed upstream; refusing unsafe patch")
s = s.replace(old_status, new_status)

old_status_error = '''    papplDeviceError(device, "Unable to get USB port status: %s",  libusb_strerror((enum libusb_error)error));'''
new_status_error = old_status_error + "\n    status |= PAPPL_PREASON_OFFLINE;"
if s.count(old_status_error) != 1:
    raise SystemExit("PAPPL USB status error block changed upstream; refusing unsafe patch")
s = s.replace(old_status_error, new_status_error)
p.write_text(s)
PYUSB

# PAPPL 1.4.x advertises URF unconditionally. URF/Apple Raster carries a
# single square resolution value, while this printer is natively 1200x600.
# For asymmetric drivers, advertise PWG Raster only to avoid macOS sending
# 1200x1200 data that would otherwise be vertically cropped by the 1200x600
# backend. The patch is intentionally structural and fail-closed.
python3 - "$WORK/src/pappl/pappl/printer-driver.c" <<'PYURF'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()

lines = s.splitlines(True)
idx = next((i for i,l in enumerate(lines) if 'pdf_supported;' in l and 'Is PDF supported?' in l), None)
if idx is None or any('urf_supported' in l for l in lines[max(0, idx-3):idx+4]):
    raise SystemExit('PAPPL capability declaration changed upstream; refusing URF patch')
indent = lines[idx][:len(lines[idx]) - len(lines[idx].lstrip())]
lines[idx] = lines[idx].replace('pdf_supported;', 'pdf_supported,', 1)
lines.insert(idx + 1, indent + 'urf_supported;\t// Is URF safe for this driver?\n')
s = ''.join(lines)

needle = '  papplLogPrinter(printer, PAPPL_LOGLEVEL_DEBUG, "JPEG is %s, PDF is %s.", jpeg_supported ? "supported" : "not supported", pdf_supported ? "supported" : "not supported");\n'
if s.count(needle) != 1:
    raise SystemExit('PAPPL JPEG/PDF capability block changed upstream; refusing URF patch')
calc = '''  urf_supported = data->num_resolution > 0;\n  for (i = 0; urf_supported && i < (cups_len_t)data->num_resolution; i ++)\n  {\n    if (data->x_resolution[i] != data->y_resolution[i])\n      urf_supported = false;\n  }\n  papplLogPrinter(printer, PAPPL_LOGLEVEL_DEBUG, "URF is %s for this driver.", urf_supported ? "supported" : "disabled for asymmetric resolution");\n'''
s = s.replace(needle, needle + calc, 1)

needle = '  svalues[num_values ++] = "image/urf";\n'
if s.count(needle) != 1:
    raise SystemExit('PAPPL URF document-format line changed upstream; refusing URF patch')
s = s.replace(needle, '  if (urf_supported)\n    svalues[num_values ++] = "image/urf";\n', 1)

needle = '  for (preferred = "image/urf", filter = (_pappl_mime_filter_t *)cupsArrayGetFirst(system->filters);'
if s.count(needle) != 1:
    raise SystemExit('PAPPL preferred format loop changed upstream; refusing URF patch')
s = s.replace(needle, '  for (preferred = urf_supported ? "image/urf" : "image/pwg-raster", filter = (_pappl_mime_filter_t *)cupsArrayGetFirst(system->filters);', 1)

comment = s.find('  // urf-supported\n')
if comment < 0:
    raise SystemExit('PAPPL urf-supported block missing; refusing URF patch')
pos = s.find('  if (data->num_resolution > 0)', comment)
if pos < 0 or pos > comment + 300:
    raise SystemExit('PAPPL urf-supported condition changed upstream; refusing URF patch')
s = s[:pos] + s[pos:].replace('  if (data->num_resolution > 0)', '  if (urf_supported && data->num_resolution > 0)', 1)
p.write_text(s)
PYURF

tar -xzf "$WORK/foo2zjs.tgz" --strip-components=1 -C "$WORK/src/foo2zjs-usb"
tar -xzf "$WORK/foo2zjs.tgz" --strip-components=1 -C "$WORK/src/foo2zjs-network"

# USB direct keeps upstream HP Pro status/backchannel requests intact.
# RAW print-server mode gets its own encoder with only those requests removed.
python3 - "$WORK/src/foo2zjs-network/foo2zjs.c" <<'PYEOF'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()
lines = [
    '\tfprintf(fp, "@PJL INFO STATUS\\n");\n',
    '\tfprintf(fp, "@PJL USTATUS DEVICE = ON\\n");\n',
    '\tfprintf(fp, "@PJL USTATUS JOB = ON\\n");\n',
    '\tfprintf(fp, "@PJL USTATUS PAGE = ON\\n");\n',
    '\tfprintf(fp, "@PJL USTATUS TIMED = 30\\n");\n',
]
for line in lines:
    count = s.count(line)
    if count != 1:
        raise SystemExit(f"expected exactly one backchannel line, got {count}: {line!r}")
    s = s.replace(line, '')
p.write_text(s)
PYEOF

JOBS="$(sysctl -n hw.logicalcpu)"
(
  cd "$WORK/src/openssl"
  ./Configure darwin64-arm64-cc no-shared no-tests --prefix="$DEPS" --openssldir="$DEPS/ssl" -mmacosx-version-min=13.0
  make -j"$JOBS"
  make install_sw
)
export CPPFLAGS="-I$DEPS/include"
export LDFLAGS="-L$DEPS/lib"
export PKG_CONFIG_PATH="$DEPS/lib/pkgconfig"
(
  cd "$WORK/src/libcups"
  CFLAGS="-arch arm64" ./configure --prefix="$DEPS" --disable-shared --disable-dbus --with-pdfrip=none --with-tls=openssl
  make -j"$JOBS"
  make install
)
(
  cd "$WORK/src/libusb"
  ./configure --prefix="$DEPS" --enable-static --disable-shared
  make -j"$JOBS"
  make install
)
(
  cd "$WORK/src/pappl"
  CFLAGS="-arch arm64" ./configure --prefix="$DEPS" --disable-shared --disable-libjpeg --disable-libpng --disable-libpam --enable-libusb --with-tls=openssl \
    --with-papplstatedir="/Library/Application Support/HP-M1132-Printer-App"
  make -j"$JOBS"
  make install
)

build_foo() {
  local dir="$1"
  (
    cd "$dir"
    rm -f ./*.o foo2zjs
    cc -O2 -Wall -Wextra -c jbig.c jbig_ar.c
    make foo2zjs LIBJBG="jbig.o jbig_ar.o"
  )
}

build_foo "$WORK/src/foo2zjs-usb"
build_foo "$WORK/src/foo2zjs-network"

if ! strings "$WORK/src/foo2zjs-usb/foo2zjs" | grep -q '@PJL USTATUS DEVICE = ON'; then
  echo "ERROR: USB foo2zjs lost its expected PJL backchannel requests." >&2
  exit 1
fi
if strings "$WORK/src/foo2zjs-network/foo2zjs" | grep -Eq '@PJL (INFO STATUS|USTATUS )'; then
  echo "ERROR: network foo2zjs still contains PJL backchannel requests." >&2
  exit 1
fi

export PKG_CONFIG_PATH="$DEPS/lib/pkgconfig:$PKG_CONFIG_PATH"
make -C "$ROOT" clean all CC=clang VERSION="$VERSION" \
  CFLAGS="-O2 -Wall -Wextra -Werror -Werror=incompatible-function-pointer-types"

STAGE="$WORK/pkgroot/Library/PrinterApplications/HP-M1132"
rm -rf "$WORK/pkgroot" "$OUT/HP M1132 Driver.app"
mkdir -p \
  "$STAGE/bin" \
  "$STAGE/Resources/bin" \
  "$STAGE/Resources/cups" \
  "$STAGE/Resources/src" \
  "$STAGE/Resources/licenses" \
  "$STAGE/lib" \
  "$WORK/pkgroot/Library/LaunchDaemons" \
  "$WORK/pkgroot/Library/Application Support/HP-M1132-Printer-App" \
  "$WORK/pkgroot/Applications"

cp "$ROOT/hp-m1132-printer-app" "$STAGE/bin/"
# Use Apple's system CUPS API in a separate process, isolated from libcups3.
env -u CPPFLAGS -u LDFLAGS xcrun clang -O2 -Wall -arch arm64 -mmacosx-version-min=13.0 \
  "$ROOT/macos/queue-state.c" -lcups -o "$STAGE/bin/hp-m1132-queue-state"
codesign --force --sign - "$STAGE/bin/hp-m1132-queue-state"
codesign --verify --strict "$STAGE/bin/hp-m1132-queue-state"
cp "$ROOT/macos/configure-printer.sh" "$STAGE/bin/hp-m1132-configure"
cp "$WORK/src/foo2zjs-network/foo2zjs" "$STAGE/Resources/bin/foo2zjs-network"
cp "$WORK/src/foo2zjs-usb/foo2zjs" "$STAGE/Resources/bin/foo2zjs-usb"
cp -R "$DEPS/share/libcups3/." "$STAGE/Resources/cups/"
# Ship the exact patched corresponding source for the GPL helper, not just the
# pristine upstream archive. Build artefacts are excluded.
tar -czf "$STAGE/Resources/src/foo2zjs-network-patched-source.tar.gz" \
  --exclude='*.o' --exclude=foo2zjs --exclude=zjsdecode --exclude='*.dSYM' \
  -C "$WORK/src" foo2zjs-network
tar -czf "$STAGE/Resources/src/foo2zjs-usb-pristine-source.tar.gz" \
  --exclude='*.o' --exclude=foo2zjs --exclude=zjsdecode --exclude='*.dSYM' \
  -C "$WORK/src" foo2zjs-usb
cp "$WORK/foo2zjs.tgz" "$STAGE/Resources/src/foo2zjs-upstream-source.tar.gz"
cp "$WORK/libusb.tbz2" "$STAGE/Resources/src/libusb-${LIBUSB_VER}-source.tar.bz2"
cp "$ROOT/THIRD_PARTY.md" "$ROOT/LICENSE" "$STAGE/Resources/licenses/"
[[ -f "$WORK/src/foo2zjs-usb/COPYING" ]] && cp "$WORK/src/foo2zjs-usb/COPYING" "$STAGE/Resources/licenses/foo2zjs-COPYING" || true
[[ -f "$WORK/src/pappl/LICENSE" ]] && cp "$WORK/src/pappl/LICENSE" "$STAGE/Resources/licenses/PAPPL-LICENSE" || true
[[ -f "$WORK/src/libcups/LICENSE" ]] && cp "$WORK/src/libcups/LICENSE" "$STAGE/Resources/licenses/libcups-LICENSE" || true
[[ -f "$WORK/src/openssl/LICENSE.txt" ]] && cp "$WORK/src/openssl/LICENSE.txt" "$STAGE/Resources/licenses/OpenSSL-LICENSE.txt" || true
[[ -f "$WORK/src/libusb/COPYING" ]] && cp "$WORK/src/libusb/COPYING" "$STAGE/Resources/licenses/libusb-COPYING" || true

(cd "$ROOT" && tar -czf "$STAGE/Resources/src/hp-m1132-printer-app-source.tar.gz" \
  -C "$ROOT" Makefile VERSION LICENSE README.md THIRD_PARTY.md CHANGELOG.md \
  "Build and Install.command" src scripts macos tests/*.c tests/*.sh tests/*.py tests/pappl14_stub)

chmod 755 "$STAGE/bin/hp-m1132-printer-app" "$STAGE/bin/hp-m1132-configure" "$STAGE/Resources/bin/foo2zjs-network" "$STAGE/Resources/bin/foo2zjs-usb"
python3 "$ROOT/scripts/bundle-dylibs.py" "$STAGE/bin/hp-m1132-printer-app" "$STAGE/lib"

cp "$ROOT/macos/com.alessia.hp-m1132-printer-app.plist" "$WORK/pkgroot/Library/LaunchDaemons/"
cp "$ROOT/macos/hp-m1132-printer-app.conf" "$WORK/pkgroot/Library/Application Support/HP-M1132-Printer-App/"
plutil -lint "$WORK/pkgroot/Library/LaunchDaemons/com.alessia.hp-m1132-printer-app.plist" >/dev/null

# Reject non-relocatable Homebrew/build-tree dylib references.
audit_macho() {
  local f="$1" dep
  while IFS= read -r dep; do
    case "$dep" in
      /System/Library/*|/usr/lib/*|@rpath/*|@loader_path/*|@executable_path/*) ;;
      "") ;;
      *)
        echo "ERROR: unbundled Mach-O dependency in $f: $dep" >&2
        return 1
        ;;
    esac
  done < <(otool -L "$f" | tail -n +2 | awk '{print $1}')
}

audit_macho "$STAGE/bin/hp-m1132-printer-app"
for dylib in "$STAGE"/lib/*.dylib; do
  [[ -e "$dylib" ]] || continue
  audit_macho "$dylib"
done

codesign --force --sign - "$STAGE/Resources/bin/foo2zjs-network"
codesign --force --sign - "$STAGE/Resources/bin/foo2zjs-usb"
for dylib in "$STAGE"/lib/*.dylib; do
  [[ -e "$dylib" ]] || continue
  codesign --force --sign - "$dylib"
done
codesign --force --sign - "$STAGE/bin/hp-m1132-printer-app"
codesign --verify --strict "$STAGE/bin/hp-m1132-printer-app"

# Runtime smoke tests before packaging.
export PATH="$STAGE/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export CUPS_DATADIR="$STAGE/Resources/cups"
export M1132_FOO2ZJS_NETWORK="$STAGE/Resources/bin/foo2zjs-network"
export M1132_FOO2ZJS_USB="$STAGE/Resources/bin/foo2zjs-usb"
"$STAGE/bin/hp-m1132-printer-app" drivers | grep -q hp_m1132_zjs
"$STAGE/Resources/bin/foo2zjs-network" -V >/dev/null
"$STAGE/Resources/bin/foo2zjs-usb" -V >/dev/null

SMOKE_PBM="$WORK/smoke.pbm"
SMOKE_ZJS_NET="$WORK/smoke-network.zjs"
SMOKE_ZJS_USB="$WORK/smoke-usb.zjs"
{ printf 'P4\n128 64\n'; dd if=/dev/zero bs=1024 count=1 2>/dev/null; } > "$SMOKE_PBM"
"$STAGE/Resources/bin/foo2zjs-network" -z2 -P -L0 -r1200x600 -g128x64 -p9 < "$SMOKE_PBM" > "$SMOKE_ZJS_NET"
"$STAGE/Resources/bin/foo2zjs-usb" -z2 -P -L0 -r1200x600 -g128x64 -p9 < "$SMOKE_PBM" > "$SMOKE_ZJS_USB"
test -s "$SMOKE_ZJS_NET"
test -s "$SMOKE_ZJS_USB"
if strings "$SMOKE_ZJS_NET" | grep -Eq '@PJL (INFO STATUS|USTATUS )'; then
  echo "ERROR: network smoke ZjStream contains a backchannel request." >&2
  exit 1
fi
if ! strings "$SMOKE_ZJS_USB" | grep -q '@PJL USTATUS DEVICE = ON'; then
  echo "ERROR: USB smoke ZjStream does not contain expected backchannel requests." >&2
  exit 1
fi

APP="$WORK/pkgroot/Applications/HP M1132 Driver.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
xcrun swiftc -swift-version 5 -parse-as-library -O -target arm64-apple-macos13.0 \
  "$ROOT/macos/Setup.swift" -o "$APP/Contents/MacOS/HP-M1132-Driver"
python3 - "$APP/Contents/Info.plist" "$PKG_VERSION" <<'PYAPP'
import plistlib, sys
with open(sys.argv[1], "wb") as target:
    plistlib.dump(dict(CFBundleName="HP M1132 Driver", CFBundleDisplayName="HP M1132 Driver",
        CFBundleIdentifier="com.alessia.hp-m1132.setup", CFBundleExecutable="HP-M1132-Driver",
        CFBundleVersion=sys.argv[2], CFBundleShortVersionString=sys.argv[2],
        CFBundleIconFile="Printer.icns", CFBundlePackageType="APPL",
        CFBundleDevelopmentRegion="ru", NSHighResolutionCapable=True,
        LSMinimumSystemVersion="13.0", NSPrincipalClass="NSApplication"), target)
PYAPP
ICONSET="$WORK/Printer.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$ROOT/macos/Printer.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size*2))" "$((size*2))" "$ROOT/macos/Printer.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Printer.icns"
plutil -lint "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$WORK/pkgroot/Applications/HP M1132 Driver.app"
ditto "$WORK/pkgroot/Applications/HP M1132 Driver.app" "$OUT/HP M1132 Driver.app"

find "$WORK/pkgroot" -name '._*' -type f -delete
# Always replace the previous AppleScript app in /Applications on upgrade.
pkgbuild --analyze --root "$WORK/pkgroot" "$WORK/components.plist"
python3 - "$WORK/components.plist" <<'PYCOMP'
import plistlib, sys
with open(sys.argv[1], 'rb') as f:
    components = plistlib.load(f)
for bundle in components:
    if bundle["RootRelativeBundlePath"].endswith("HP M1132 Driver.app"):
        bundle.update(BundleIsRelocatable=False, BundleOverwriteAction="upgrade")
with open(sys.argv[1], 'wb') as f:
    plistlib.dump(components, f)
PYCOMP
pkgbuild --root "$WORK/pkgroot" --component-plist "$WORK/components.plist" --scripts "$ROOT/macos/pkg-scripts" \
  --identifier com.alessia.hp-m1132-printer-app \
  --version "$PKG_VERSION" \
  --min-os-version 13.0 \
  "$OUT/HP-M1132-Driver-${VERSION}.pkg"

cp "$ROOT/macos/Uninstall.command" "$OUT/Uninstall HP M1132.command"
cp "$ROOT/macos/Diagnostics.command" "$OUT/Diagnostics HP M1132.command"
chmod +x "$OUT/Uninstall HP M1132.command" "$OUT/Diagnostics HP M1132.command"

printf '\nBuilt successfully:\n'
ls -lh "$OUT/HP-M1132-Driver-${VERSION}.pkg" \
  "$OUT/HP M1132 Driver.app" \
  "$OUT/Uninstall HP M1132.command" \
  "$OUT/Diagnostics HP M1132.command"
