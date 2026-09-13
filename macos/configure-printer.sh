#!/bin/bash
set -euo pipefail

BIN="/Library/PrinterApplications/HP-M1132/bin/hp-m1132-printer-app"
BASE="/Library/PrinterApplications/HP-M1132"
STATE_BASE="/Library/Application Support/HP-M1132-Printer-App"
STATE="$STATE_BASE/lib/hp-m1132-printer-app.state"
PLIST="/Library/LaunchDaemons/com.alessia.hp-m1132-printer-app.plist"
LABEL="com.alessia.hp-m1132-printer-app"
PRINTER="HP_M1132"
MAC_QUEUE="HP_M1132_Native"
CUPS_GATED=0
TRANSACTION_OPEN=0
BACKUP=""

PHYSICAL_URI="${1:-}"
LOCATION="${2:-HP M1132}"

case "$PHYSICAL_URI" in
  usb://*|m1132raw://*) ;;
  *) echo "Unsupported physical URI: $PHYSICAL_URI" >&2; exit 64 ;;
esac

export PATH="$BASE/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export CUPS_DATADIR="$BASE/Resources/cups"
export XDG_CONFIG_HOME="$STATE_BASE"
export M1132_FOO2ZJS_NETWORK="$BASE/Resources/bin/foo2zjs-network"
export M1132_FOO2ZJS_USB="$BASE/Resources/bin/foo2zjs-usb"

wait_service() {
  local i=0
  while ! /usr/bin/nc -z localhost 8132 >/dev/null 2>&1; do
    i=$((i + 1))
    if [ "$i" -ge 40 ]; then
      echo "PAPPL service did not open localhost:8132" >&2
      return 1
    fi
    /bin/sleep 0.25
  done
}

start_service() {
  if ! /usr/bin/nc -z localhost 8132 >/dev/null 2>&1; then
    /bin/launchctl kickstart "system/$LABEL" >/dev/null
  fi
  wait_service
}

restart_service() {
  /bin/launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
  /bin/launchctl bootstrap system "$PLIST"
  /bin/launchctl enable "system/$LABEL"
  /bin/launchctl kickstart "system/$LABEL" >/dev/null
  wait_service
}

queue_exists() {
  "$BIN" printers | /usr/bin/grep -Fxq "$PRINTER"
}

assert_idle() {
  local jobs
  if ! jobs="$("$BIN" jobs -d "$PRINTER" 2>&1)"; then
    echo "Unable to inspect PAPPL jobs before reconfiguration:" >&2
    printf '%s\n' "$jobs" >&2
    return 1
  fi

  if printf '%s\n' "$jobs" | /usr/bin/awk '
      NF >= 2 && $2 !~ /^(completed|canceled|aborted)$/ { busy=1 }
      END { exit busy ? 0 : 1 }
    '; then
    echo "HP_M1132 has an active or non-terminal job. Cancel/finish it before changing transport." >&2
    printf '%s\n' "$jobs" >&2
    return 1
  fi
}

release_cups_gate() {
  if [[ "$CUPS_GATED" == 1 ]] && [[ -x /usr/sbin/cupsenable ]]; then
    /usr/sbin/cupsenable "$MAC_QUEUE" >/dev/null 2>&1 || true
  fi
  CUPS_GATED=0
}

cleanup() {
  local rc=$?
  trap - EXIT
  set +e
  if [[ "$TRANSACTION_OPEN" == 1 && -n "$BACKUP" && -f "$BACKUP" && ! -L "$BACKUP" ]]; then
    if restore_snapshot "$BACKUP"; then
      /bin/rm -f "$BACKUP"
    else
      echo "ERROR: automatic rollback failed; preserving snapshot: $BACKUP" >&2
    fi
  fi
  release_cups_gate
  exit "$rc"
}
trap cleanup EXIT

restore_snapshot() {
  local backup="$1"
  echo "New physical queue failed. Restoring previous PAPPL state..." >&2
  /bin/launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
  /bin/cp -p "$backup" "$STATE"
  /usr/sbin/chown root:wheel "$STATE"
  /bin/chmod 600 "$STATE"
  restart_service
  queue_exists || { echo "Rollback state loaded, but $PRINTER is missing." >&2; return 1; }
}

recover_interrupted_transaction() {
  local f newest="" owner
  shopt -s nullglob
  for f in "$STATE".rollback.*; do
    [[ -f "$f" && ! -L "$f" ]] || continue
    owner="$(/usr/bin/stat -f '%Su' "$f" 2>/dev/null || true)"
    [[ "$owner" == root ]] || continue
    if [[ -z "$newest" || "$f" -nt "$newest" ]]; then
      newest="$f"
    fi
  done
  shopt -u nullglob

  [[ -n "$newest" ]] || return 0

  if queue_exists; then
    # A previous transaction reached the new queue before interruption.
    /bin/rm -f "$STATE".rollback.*
  else
    echo "Recovering an interrupted HP M1132 reconfiguration..." >&2
    restore_snapshot "$newest"
    /bin/rm -f "$STATE".rollback.*
  fi
}

add_physical_queue() {
  "$BIN" add -d "$PRINTER" -v "$PHYSICAL_URI" -m hp_m1132_zjs \
    -o media=iso_a4_210x297mm \
    -o media-source=auto \
    -o media-type=stationery \
    -o print-quality=normal
}

[[ -x "$BIN" ]] || { echo "Printer Application binary is not installed." >&2; exit 66; }
[[ -f "$PLIST" ]] || { echo "LaunchDaemon plist is missing." >&2; exit 66; }

start_service
recover_interrupted_transaction

if queue_exists; then
  # Stop the normal macOS/CUPS ingress while changing the physical PAPPL
  # queue. The local PAPPL endpoint is still protected by repeated job checks.
  if /usr/bin/lpstat -p "$MAC_QUEUE" >/dev/null 2>&1 && [[ -x /usr/sbin/cupsdisable ]]; then
    /usr/sbin/cupsdisable "$MAC_QUEUE" >/dev/null 2>&1 || true
    CUPS_GATED=1
  fi

  assert_idle || exit 75

  # Quiesce PAPPL before taking the rollback copy. This flushes any pending
  # state update and gives us a coherent snapshot rather than racing its writer.
  /bin/launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
  if [[ ! -f "$STATE" || -L "$STATE" ]]; then
    # Bring the old configuration back before returning an error.
    restart_service || true
    echo "Persistent PAPPL state is unavailable; refusing destructive reconfiguration." >&2
    exit 74
  fi

  BACKUP="$STATE.rollback.$$"
  /bin/cp -p "$STATE" "$BACKUP"
  /usr/sbin/chown root:wheel "$BACKUP"
  /bin/chmod 600 "$BACKUP"
  TRANSACTION_OPEN=1

  # Restart from the snapshot, then perform the minimal delete/create window.
  if ! restart_service; then
    exit 70
  fi

  # Pause before the second job check. A job that raced the first check will
  # now remain visible as non-terminal instead of starting under our feet.
  "$BIN" pause -d "$PRINTER" >/dev/null 2>&1 || true
  if ! assert_idle; then
    exit 75
  fi

  if ! "$BIN" delete -d "$PRINTER"; then
    "$BIN" resume -d "$PRINTER" >/dev/null 2>&1 || true
    echo "Unable to delete the old PAPPL physical queue; restoring the saved state." >&2
    exit 72
  fi

  if ! add_physical_queue; then
    exit 76
  fi
else
  add_physical_queue
fi

# Do not discard the rollback snapshot until the replacement physical queue is
# visible through PAPPL. A nominally successful add must not make rollback
# impossible if the server failed to commit or expose the queue.
queue_exists || { echo "$PRINTER was not created." >&2; exit 77; }
if [[ "$TRANSACTION_OPEN" == 1 ]]; then
  TRANSACTION_OPEN=0
  /bin/rm -f "$BACKUP"
  BACKUP=""
fi

# The macOS-facing queue is stable across USB/RAW changes. Re-running lpadmin
# updates metadata and repairs it if the user removed or modified it manually.
/usr/sbin/lpadmin -p "$MAC_QUEUE" \
  -D "HP LaserJet M1132 Native" \
  -L "$LOCATION" \
  -E \
  -v "ipp://localhost:8132/ipp/print/$PRINTER" \
  -m everywhere
/usr/bin/lpstat -p "$MAC_QUEUE" >/dev/null
release_cups_gate

exit 0
