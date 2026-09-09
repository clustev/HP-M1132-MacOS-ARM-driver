#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
VERSION="$(tr -d '\r\n' < "$ROOT/VERSION")"
PKG="$ROOT/dist/HP-M1132-Printer-Application-${VERSION}.pkg"
"$ROOT/scripts/build-macos.sh"
[[ -f "$PKG" ]] || { echo "Expected package was not built: $PKG" >&2; exit 1; }
sudo /usr/sbin/installer -pkg "$PKG" -target /
open "/Applications/HP M1132 Setup.app"
