#!/bin/bash
set -euo pipefail

source "$(dirname "$0")/../agent.sh"
STEP="Запуск настройщика"
TARGET="$DOMAIN/$LABEL"
PRINTER="HP_M1132"
MAC_QUEUE="HP_M1132_Native"
CUPS_GATED=0
CUPS_NEW=0
MAC_URI="ipp://localhost:8132/ipp/print/$PRINTER"
TRANSACTION_OPEN=0
BACKUP=""
SMB_ID=""
PROFILES="$STATE_BASE/lib/smb-profiles"
LOCK="$STATE_BASE/lib/configuring"
LOCKED=0
STOPPED=0
FIRST_ADD=0
COMMITTED=0
umask 077

PENDING_PLIST=""
SESSION=0
CHILD=""
if [[ "${1:-}" == --session ]]; then
  SESSION=1
  shift
fi
PROBE=""
OFFLINE=0
if [[ "${1:-}" == --offline ]]; then
  OFFLINE=1
  shift
fi
DISPLAY_NAME="HP LaserJet M1132"
MANAGED=0
QUEUES="$STATE_BASE/lib/queues"
if [[ "${1:-}" == --queue ]]; then
  MAC_QUEUE="$2"
  [[ "$MAC_QUEUE" =~ ^HP_M1132_(USB|RAW|Windows)(_[A-F0-9]{12})?$ || "$MAC_QUEUE" == HP_M1132_Native ]] || exit 64
  if [[ "$MAC_QUEUE" != HP_M1132_Native ]]; then PRINTER="$MAC_QUEUE"; fi
  MAC_URI="ipp://localhost:8132/ipp/print/$PRINTER"
  MANAGED=1
  shift 2
fi
PHYSICAL_URI="${1:-}"
LOCATION="${2:-HP M1132}"

case "$PHYSICAL_URI" in
  usb://*) DISPLAY_NAME="HP LaserJet M1132 USB" ;;
  m1132raw://*) DISPLAY_NAME="HP LaserJet M1132 RAW" ;;
  --remove) [[ "$MANAGED" == 1 ]] || exit 64 ;;
  --list-usb|--discover|--check-idle|--purge) ;;
  --resume) [[ "$SESSION" == 1 && -f "$STATE" ]] || exit 66 ;;
  windows-smb)
    [[ $# == 5 && -n "$3" && -n "$4" ]] || exit 64
    DISPLAY_NAME="HP LaserJet M1132 ($3)"
    [[ -x /usr/libexec/cups/backend/smb ]] || {
      echo "В macOS отсутствует модуль печати CUPS SMB." >&2
      exit 69
    }
    ;;
  *) echo "Unsupported physical URI: $PHYSICAL_URI" >&2; exit 64 ;;
esac

if [[ "$MAC_QUEUE" =~ _[A-F0-9]{12}$ ]]; then
  case "$PHYSICAL_URI" in
    usb://*) DISPLAY_NAME="$DISPLAY_NAME (${MAC_QUEUE: -6})" ;;
    m1132raw://*) DISPLAY_NAME="$DISPLAY_NAME (${PHYSICAL_URI#*://})" ;;
    windows-smb) DISPLAY_NAME="$DISPLAY_NAME · $4" ;;
  esac
fi
for field in "$@"; do
  [[ "$field" != *$'\n'* && "$field" != *$'\r'* && "$field" != *$'\t'* ]] || exit 64
done

all_idle() (
  local printers
  printers="$("$BIN" printers)" || return 75
  while IFS= read -r PRINTER; do
    [[ -n "$PRINTER" ]] || continue
    MAC_QUEUE="$PRINTER"
    if [[ "$PRINTER" == HP_M1132 ]]; then MAC_QUEUE=HP_M1132_Native; fi
    [[ -z "$(/usr/bin/lpstat -o "$MAC_QUEUE" 2>/dev/null)" ]] || return 75
    assert_idle || return 75
  done <<< "$printers"
)

wait_service() {
  local i=0
  while ! /usr/bin/nc -z -G 1 localhost 8132 >/dev/null 2>&1; do
    if [[ -n "$CHILD" ]] && ! kill -0 "$CHILD" 2>/dev/null; then
      echo 'Движок печати завершился при запуске. Проверьте журнал.' >&2
      return 1
    fi
    i=$((i + 1))
    if [ "$i" -ge 40 ]; then
      echo "PAPPL service did not open localhost:8132" >&2
      return 1
    fi
    /bin/sleep 0.25
  done
}

stop_child() {
  if [[ -n "$CHILD" ]]; then
    kill -TERM "$CHILD" 2>/dev/null || true
    wait "$CHILD" 2>/dev/null || true
    CHILD=""
  fi
}

stop_service() {
  if [[ "$SESSION" == 1 ]]; then stop_child
  else /bin/launchctl bootout "$TARGET" >/dev/null
  fi
}

start_service() {
  if [[ "$SESSION" == 1 ]]; then
    check_port || return 1
    "$BIN" server </dev/null >>"$STATE_BASE/agent.log" 2>&1 &
    CHILD=$!
  elif ! /usr/bin/nc -z -G 1 localhost 8132 >/dev/null 2>&1; then
    /bin/launchctl kickstart "$TARGET" >/dev/null || return 1
  fi
  wait_service || return 1
  if [[ -n "$CHILD" ]]; then kill -0 "$CHILD" 2>/dev/null || return 1; fi
}

restart_service() {
  if [[ "$SESSION" == 1 ]]; then
    stop_child
    start_service
  else
    register_agent || return 1
    wait_service
  fi
}

queue_exists() {
  local printers
  printers="$("$BIN" printers)" || return 2
  /usr/bin/grep -Fxq "$PRINTER" <<< "$printers"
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

drop_profile() {
  local id="$1"
  if "$BIN" --smb-remove "$id"; then
    /bin/rm -f "$PROFILES/$id"
  else
    echo "Не удалось удалить старый профиль SMB из Связки ключей." >&2
    return 1
  fi
}

prepare_profile() {
  local server="$1" share="$2" login="$3"
  /bin/mkdir -p "$PROFILES"
  SMB_ID="$(/usr/bin/uuidgen)"
  [[ "$SMB_ID" =~ ^[A-Fa-f0-9-]{36}$ ]] || exit 65
  # The marker contains no credentials. Keep older profiles intact until commit.
  (set -C; : > "$PROFILES/$SMB_ID")
  if [[ -n "$login" ]]; then
    if [[ "$SESSION" == 1 ]]; then
      # Keep the control pipe open after consuming exactly one password line.
      local secret
      IFS= read -r secret || return 65
      printf '%s\n' "$secret" | "$BIN" --smb-save "$SMB_ID" "$server" "$share" "$login"
      unset secret
    else
      "$BIN" --smb-save "$SMB_ID" "$server" "$share" "$login"
    fi
  else
    "$BIN" --smb-save "$SMB_ID" "$server" "$share" "" </dev/null
  fi
  PHYSICAL_URI="m1132smb://localhost/$SMB_ID"
}

cleanup() {
  local rc=$? keep_profile=0
  trap - EXIT INT TERM HUP
  set +e
  if [[ "$rc" != 0 ]]; then
    printf 'HP M1132 • %s (код %d)\n' "$STEP" "$rc" >&2
  fi
  if [[ "$LOCKED" == 1 ]]; then /bin/rm -f "$LOCK/probe" "$LOCK/answer"; fi
  if [[ "$TRANSACTION_OPEN" == 1 ]]; then
    if restore_snapshot "$BACKUP"; then
      /bin/rm -f "$BACKUP"
    else
      keep_profile=1
      echo "ERROR: automatic rollback failed; preserving snapshot: $BACKUP" >&2
    fi
  elif [[ "$STOPPED" == 1 ]]; then
    restart_service || echo "PAPPL restart failed." >&2
  elif [[ "$FIRST_ADD" == 1 && "$COMMITTED" == 0 ]]; then
    "$BIN" delete -d "$PRINTER" >/dev/null 2>&1 || keep_profile=1
  fi
  if [[ "$COMMITTED" == 0 && "$keep_profile" == 0 && -n "$SMB_ID" ]]; then
    drop_profile "$SMB_ID"
  fi
  if [[ "$CUPS_NEW" == 1 && "$COMMITTED" == 0 && "$(queue_state)" == enabled ]]; then
    /usr/sbin/lpadmin -x "$MAC_QUEUE" || echo "Check macOS queue cleanup." >&2
  fi
  release_cups_gate
  if [[ "$LOCKED" == 1 ]]; then
    /bin/rm -f "$STATE.stage.$$" "$STATE.restore.$$" "$LOCK/pid" "$LOCK/icon.ppd" "$LOCK/record"
    /bin/rmdir "$LOCK"
  fi
  if [[ -n "$PENDING_PLIST" ]]; then /bin/rm -f "$PENDING_PLIST"; fi
  if [[ "$SESSION" == 1 && "$rc" == 0 && -n "$CHILD" && "$PHYSICAL_URI" != --list-usb ]]; then
    # EOF on the result pipe signals that setup finished. The separate stdin
    # pipe is owned by SwiftUI. Closing it (including on app exit) stops PAPPL.
    trap 'stop_child; exit 0' INT TERM HUP
    printf '\nM1132_SESSION_READY\n'
    exec >/dev/null 2>&1
    IFS= read -r _ || true
  fi
  stop_child
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

restore_snapshot() {
  local backup="$1"
  echo "New physical queue failed. Restoring previous PAPPL state..." >&2
  stop_service 2>/dev/null || true
  [[ -f "$backup" && ! -L "$backup" ]] || return 1
  /bin/cp -p "$backup" "$STATE.restore.$$" || return 1
  /bin/chmod 600 "$STATE.restore.$$" || return 1
  /bin/mv -f "$STATE.restore.$$" "$STATE" || return 1
  /usr/bin/cmp -s "$backup" "$STATE" || return 1
  restart_service || return 1
  "$BIN" printers >/dev/null || return 1
}

recover_interrupted_transaction() {
  local f newest="" owner
  shopt -s nullglob
  for f in "$STATE".rollback.*; do
    [[ -f "$f" && ! -L "$f" ]] || continue
    owner="$(/usr/bin/stat -f '%u' "$f" 2>/dev/null || true)"
    [[ "$owner" == "$UID" ]] || continue
    if [[ -z "$newest" || "$f" -nt "$newest" ]]; then
      newest="$f"
    fi
  done
  shopt -u nullglob

  [[ -n "$newest" ]] || return 0

  echo "Recovering an interrupted HP M1132 reconfiguration..." >&2
  restore_snapshot "$newest"
  /bin/rm -f "$STATE".rollback.*
}

finish_removal() {
  if [[ "$HAVE_MAC" == 1 ]]; then
    jobs="$(/usr/bin/lpstat -o "$MAC_QUEUE")"
    [[ -z "$jobs" ]] || exit 75
    admin_queue remove -x "$MAC_QUEUE"
  fi
  CUPS_GATED=0
  if [[ -n "$BACKUP" ]]; then /bin/rm -f "$BACKUP"; fi
  TRANSACTION_OPEN=0 COMMITTED=1 STOPPED=0
  /bin/rm -f "$record"
  if [[ -n "$old_id" ]]; then drop_profile "$old_id"; fi
  exit 0
}

add_physical_queue() {
  STEP="Создание очереди PAPPL"
  if [[ -n "$PROBE" && "$OFFLINE" == 0 ]]; then
    printf '%s\n%s\n' "$PHYSICAL_URI" "$PROBE" > "$LOCK/probe" || return 1
  fi
  "$BIN" add -d "$PRINTER" -v "$PHYSICAL_URI" -m hp_m1132_zjs \
    -o media=iso_a4_210x297mm \
    -o media-source=auto \
    -o media-type=stationery \
    -o print-quality=normal
}

[[ -x "$BIN" ]] || { echo "Printer Application binary is not installed." >&2; exit 66; }
if [[ "$PHYSICAL_URI" == --check-idle ]]; then
  STEP="Проверка очереди"
  [[ -z "$(/usr/bin/lpstat -o "$MAC_QUEUE" 2>/dev/null)" ]] || exit 75
  /usr/bin/nc -z -G 1 localhost 8132 >/dev/null 2>&1 || exit 0
  if [[ "$MANAGED" == 1 ]]; then queue_exists && assert_idle || exit 75; else all_idle || exit 75; fi
  exit 0
fi
if [[ "$PHYSICAL_URI" == --purge ]]; then
  mkdir -p "$STATE_BASE/lib"
  /bin/mkdir "$LOCK" || exit 75
  LOCKED=1
  if agent_loaded; then all_idle || exit 75; fi
  pending_queues=()
  legacy_seen=0
  for record in "$QUEUES"/HP_M1132_* "$QUEUES/HP_M1132_Native"; do
    if [[ "$record" == "$QUEUES/HP_M1132_Native" && -f "$record" && "${legacy_seen:-0}" == 1 ]]; then continue; fi
    if [[ "$record" == "$QUEUES/HP_M1132_Native" ]]; then legacy_seen=1; fi
    MAC_QUEUE="${record##*/}"
    [[ "$MAC_QUEUE" =~ ^HP_M1132_(USB|RAW|Windows)(_[A-F0-9]{12})?$ || "$MAC_QUEUE" == HP_M1132_Native ]] || continue
    current="$(queue_state)"
    [[ "$current" != missing ]] || continue
    jobs="$(/usr/bin/lpstat -o "$MAC_QUEUE")"
    [[ -z "$jobs" ]] || exit 75
    pending_queues+=("$MAC_QUEUE")
  done
  for MAC_QUEUE in "${pending_queues[@]:-}"; do
    [[ -n "$MAC_QUEUE" ]] || continue
    admin_queue remove -x "$MAC_QUEUE"
  done
  if agent_loaded; then /bin/launchctl bootout "$TARGET"; fi
  for marker in "$PROFILES"/*; do
    [[ -f "$marker" ]] || continue
    drop_profile "${marker##*/}"
  done
  /bin/rm -f "$PLIST"
  /bin/rm -rf "$STATE_BASE"
  LOCKED=0
  exit 0
fi
if [[ "$PHYSICAL_URI" == --discover ]]; then
  if /usr/bin/nc -z -G 1 localhost 8132 >/dev/null 2>&1; then
    cd "$STATE_BASE"
    "$BIN" devices -o verbose | /usr/bin/awk '/^usb:\/\// {u=$0;next} /^[^[:space:]]/ {u=""} /M1132/ && u!="" {print u;u=""}'
    exit 0
  fi
  SESSION=1
  PHYSICAL_URI=--list-usb
fi
STEP="Запуск фоновой службы"
prepare_agent
if [[ "$PHYSICAL_URI" == --resume ]]; then
  start_service
  printers="$("$BIN" printers)"
  [[ -n "$printers" ]] || exit 77
  exit 0
fi

if [[ "$PHYSICAL_URI" == --list-usb ]]; then
  STEP="Поиск USB-принтера"
  start_service
  "$BIN" devices -o verbose | /usr/bin/awk '
    /^usb:\/\// { u=$0; next }
    /^[^[:space:]]/ { u="" }
    /M1132/ && u != "" { print u; u="" }
  '
  exit 0
fi
if [[ "$PHYSICAL_URI" == m1132raw://* ]]; then
  STEP="Проверка адреса RAW"
  "$BIN" --check-raw "$PHYSICAL_URI"
  PROBE="$PHYSICAL_URI"
fi
if ! /bin/mkdir "$LOCK" 2>/dev/null; then
  echo "Настройка уже запущена. Если она аварийно завершилась, проверь $LOCK/pid." >&2
  exit 75
fi
LOCKED=1
echo "$$" > "$LOCK/pid"
STEP="Запуск локальной службы PAPPL на порту 8132"
start_service
STEP="Восстановление предыдущей настройки"
recover_interrupted_transaction
old_id=""
if [[ "$MANAGED" == 1 ]]; then
  mkdir -p "$QUEUES"
  record="$QUEUES/$MAC_QUEUE"
  if [[ -f "$record" ]]; then old_id="$(/usr/bin/sed -n '5p' "$record")"
  elif [[ "$PRINTER" == HP_M1132 && -f "$STATE" ]]; then
    old_id="$(/usr/bin/sed -n 's|^<Printer .*name="HP_M1132".*uri="m1132smb://localhost/\([A-Fa-f0-9-]*\)".*|\1|p' "$STATE")"
  fi
fi
if [[ "$PHYSICAL_URI" == usb://* ]]; then
  STEP="Принтер не найден. Проверьте USB-кабель и питание"
  devices="$("$BIN" devices -o verbose)"
  /usr/bin/grep -Fxq "$PHYSICAL_URI" <<< "$devices" || exit 69
fi
if [[ "$PHYSICAL_URI" == windows-smb ]]; then
  STEP="Сохранение профиля Windows в Связке ключей"
  prepare_profile "$3" "$4" "$5"
  PROBE="m1132raw://$3:445"
fi

# Existing front-end queues have a fixed URI. Preserve their options and
# original enabled state. Refuse to overwrite an unrelated printer.
STEP="Запрос очереди $MAC_QUEUE в CUPS"
[[ -x "$QUEUE_STATE" ]] || { echo "Не установлен модуль проверки очереди." >&2; exit 66; }
HAVE_MAC=0
# A request wakes a socket-activated cupsd. Retry a transient connection
# failure, but never treat it as permission to overwrite an existing queue.
read_queue_state() {
  local result rc
  if result="$(queue_state 2>&1)"; then
    printf '%s\n' "$result"
    return 0
  else
    rc=$?
  fi
  if [[ "$rc" == 69 ]]; then
    /bin/sleep 0.5
    queue_state
  else
    printf '%s\n' "$result" >&2
    return "$rc"
  fi
}
queue_info="$(read_queue_state)"
case "$queue_info" in
  missing) ;;
  paused)
    HAVE_MAC=1
    jobs="$(/usr/bin/lpstat -o "$MAC_QUEUE")"
    [[ -z "$jobs" ]] || exit 75
    ;;
  enabled)
    HAVE_MAC=1
    STEP="Приостановка очереди macOS"
    if [[ -n "$(/usr/bin/lpstat -o "$MAC_QUEUE")" ]]; then
      echo "В очереди есть задания. Дождитесь окончания печати." >&2
      exit 75
    fi
    # Some accounts can print but cannot pause a system queue. In that case
    # guard the private queue with the PAPPL pause and second idle check below.
    if /usr/sbin/cupsdisable "$MAC_QUEUE" </dev/null 2>/dev/null; then
      CUPS_GATED=1
    fi
    ;;
  *) echo "Неизвестное состояние очереди macOS." >&2; exit 70 ;;
esac

STEP="Проверка заданий PAPPL"
if queue_exists; then
  all_idle || exit 75

  # Quiesce PAPPL before taking the rollback copy. This flushes any pending
  # state update and gives us a coherent snapshot rather than racing its writer.
  STEP="Сохранение текущего состояния PAPPL"
  stop_service
  STOPPED=1
  if [[ ! -f "$STATE" || -L "$STATE" ]]; then
    # Bring the old configuration back before returning an error.
    echo "Persistent PAPPL state is unavailable; refusing destructive reconfiguration." >&2
    exit 74
  fi

  BACKUP="$STATE.rollback.$$"
  /bin/cp -p "$STATE" "$STATE.stage.$$"
  /bin/chmod 600 "$STATE.stage.$$"
  /bin/mv -f "$STATE.stage.$$" "$BACKUP"
  TRANSACTION_OPEN=1

  # Restart from the snapshot, then perform the minimal delete/create window.
  STEP="Перезапуск службы PAPPL"
  if ! restart_service; then
    exit 70
  fi

  # Pause before the second job check. A job that raced the first check will
  # now remain visible as non-terminal instead of starting under our feet.
  STEP="Приостановка принтера PAPPL"
  "$BIN" pause -d "$PRINTER" >/dev/null || exit 75
  if ! assert_idle; then
    exit 75
  fi

  STEP="Замена физической очереди PAPPL"
  if ! "$BIN" delete -d "$PRINTER"; then
    "$BIN" resume -d "$PRINTER" >/dev/null 2>&1 || true
    echo "Unable to delete the old PAPPL physical queue; restoring the saved state." >&2
    exit 72
  fi

  if [[ "$PHYSICAL_URI" != --remove ]]; then
    if ! add_physical_queue; then
      exit 76
    fi
  fi
else
  [[ $? == 1 ]] || exit 70
  if [[ "$PHYSICAL_URI" != --remove ]]; then
    add_physical_queue
    FIRST_ADD=1
  fi
fi

if [[ "$PHYSICAL_URI" == --remove ]]; then finish_removal; fi
if [[ -f "$LOCK/probe" ]]; then
  STEP="Проверка сети из службы печати"
  /bin/rm -f "$LOCK/probe"
  # The worker opens its reply before PAPPL acknowledges Add-Printer.
  [[ -f "$LOCK/answer" ]] || { echo "Перезапустите службу печати." >&2; exit 69; }
  for ((i=0; i<180; i++)); do
    [[ -s "$LOCK/answer" ]] && break
    /bin/sleep 0.25
  done
  case "$(<"$LOCK/answer")" in
    Y) ;;
    D) echo "Проверьте доступ к локальной сети и адрес принтера." >&2; exit 82 ;;
    *) echo "Служба не смогла подключиться к серверу печати." >&2; exit 69 ;;
  esac
fi

# Do not discard the rollback snapshot until the replacement physical queue is
# visible through PAPPL. A nominally successful add must not make rollback
# impossible if the server failed to commit or expose the queue.
queue_exists || { echo "$PRINTER was not created." >&2; exit 77; }
if [[ "$HAVE_MAC" == 0 ]]; then
  STEP="Создание очереди macOS через lpadmin"
  create_queue
  CUPS_NEW=1
fi
STEP="Проверка созданной очереди macOS"
verified="$(read_queue_state)"
[[ "$verified" == enabled || "$verified" == paused ]] || {
  echo "CUPS не подтвердил создание $MAC_QUEUE." >&2
  exit 73
}
if [[ "$MANAGED" == 1 ]]; then
  if [[ "$HAVE_MAC" == 1 ]]; then
    admin_queue rename -p "$MAC_QUEUE" -D "$DISPLAY_NAME"
  fi
  install_icon || echo "Не удалось обновить значок принтера." >&2
  printf '%s\n' "$1" "${3:-}" "${4:-}" "$DISPLAY_NAME" "$SMB_ID" > "$LOCK/record"
fi
if [[ "$CUPS_GATED" == 1 ]]; then
  STEP="Возобновление очереди macOS"
  /usr/sbin/cupsenable "$MAC_QUEUE"
  CUPS_GATED=0
fi
if [[ "$MANAGED" == 1 ]]; then /bin/mv -f "$LOCK/record" "$record"; fi
if [[ "$TRANSACTION_OPEN" == 1 ]]; then
  /bin/rm -f "$BACKUP"
fi
TRANSACTION_OPEN=0 COMMITTED=1 STOPPED=0
release_cups_gate
if [[ -n "$old_id" && "$old_id" != "$SMB_ID" ]]; then drop_profile "$old_id" || true; fi
exit 0
