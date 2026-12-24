#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
VERSION="$(tr -d '\r\n' < "$ROOT/VERSION")"
DMG="$ROOT/dist/HP-M1132-Driver-${VERSION}.dmg"
"$ROOT/scripts/build-macos.sh"
[[ -f "$DMG" ]] || { echo "Expected image was not built: $DMG" >&2; exit 1; }
open "$DMG"
