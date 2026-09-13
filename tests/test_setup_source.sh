#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SETUP="$ROOT/macos/Setup.applescript"
DIAG="$ROOT/macos/Diagnostics.command"
CONFIGURE="$ROOT/macos/configure-printer.sh"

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

# A failed delete or an add that is not subsequently visible must retain the
# state rollback until cleanup can restore the old physical queue.
python3 - "$CONFIGURE" <<'PY'
from pathlib import Path
import sys
s = Path(sys.argv[1]).read_text()
delete_start = s.index('if ! "$BIN" delete -d "$PRINTER"; then')
add_start = s.index('if ! add_physical_queue; then', delete_start)
delete_failure = s[delete_start:add_start]
if 'TRANSACTION_OPEN=0' in delete_failure or '/bin/rm -f "$BACKUP"' in delete_failure:
    raise SystemExit('delete failure discards rollback before recovery')
verify = s.index('queue_exists || { echo "$PRINTER was not created."', add_start)
commit = s.index('TRANSACTION_OPEN=0', add_start)
if commit < verify:
    raise SystemExit('rollback is committed before replacement queue verification')
PY

printf '%s\n' 'setup source regressions: ok'
