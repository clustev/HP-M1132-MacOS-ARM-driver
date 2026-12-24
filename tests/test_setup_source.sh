#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SETUP="$ROOT/macos/Setup.swift"
DIAG="$ROOT/macos/Diagnostics.command"
CONFIGURE="$ROOT/macos/configure-printer.sh"

# No modal AppleScript text fields or synchronous command execution on input.
grep -Fq 'pickerStyle(.segmented)' "$SETUP"
grep -Fq 'SecureField(' "$SETUP"
grep -Fq 'DispatchQueue.global(qos: .userInitiated).async' "$SETUP"
grep -Fq '@MainActor final class SetupModel' "$SETUP"
grep -Fq 'UInt16(port)' "$SETUP"
grep -Fq 'IPv6 вводите как [fd00::1].' "$SETUP"
if grep -Eq 'display dialog|choose from list|controlTextDidChange:' "$SETUP"; then
  echo 'Unexpected script dialog or per-key callback in Setup' >&2
  exit 1
fi

grep -Fq 'ep.target,ep.port' "$SETUP"
grep -Fq '"print-color-mode", NULL, "monochrome"' "$ROOT/macos/queue-state.c"
grep -Fq '["--queue", queue, "--test", raster]' "$SETUP"
! grep -Fq '"/usr/bin/lp"' "$SETUP"
grep -Fq 'func diagnostics()' "$SETUP"
grep -Fq 'func printTest()' "$SETUP"

# A failed delete or an add that is not subsequently visible must retain the
# state rollback until cleanup can restore the old physical queue. If automatic
# restore itself fails, the snapshot must remain on disk for manual recovery.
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
cleanup_start = s.index('cleanup() {')
cleanup_end = s.index('\n}\ntrap cleanup EXIT', cleanup_start)
cleanup = s[cleanup_start:cleanup_end]
if 'restore_snapshot "$BACKUP" || true' in cleanup:
    raise SystemExit('cleanup can destroy a snapshot after a failed rollback')
if 'if restore_snapshot "$BACKUP"; then' not in cleanup or 'preserving snapshot: $BACKUP' not in cleanup:
    raise SystemExit('cleanup does not preserve rollback snapshot on restore failure')
PY

printf '%s\n' 'setup source regressions: ok'
