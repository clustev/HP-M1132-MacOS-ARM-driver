#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SETUP="$ROOT/macos/Setup.applescript"
DIAG="$ROOT/macos/Diagnostics.command"

# AppleScript reserves/terminologizes some identifiers. Using bare `host` in
# Setup compiled successfully but failed at runtime as «class HOST» (-10006).
if grep -Eqi '^[[:space:]]*set[[:space:]]+host[[:space:]]+to([[:space:]]|$)' "$SETUP"; then
  echo "ERROR: Setup.applescript reintroduced reserved AppleScript identifier: host" >&2
  exit 1
fi

grep -Fq 'set rawHost to text returned of rawDialog' "$SETUP"
grep -Fq 'cancel button "Отмена"' "$SETUP"
grep -Fq 'Порт указывать не нужно.' "$SETUP"
grep -Fq 'IPv6 вводи как [fd00::1].' "$SETUP"

# Diagnostics must distinguish a dead service from a safe loopback listener.
grep -Fq 'ERROR: port 8132 has no TCP listener.' "$DIAG"

printf '%s\n' 'setup source regressions: ok'
