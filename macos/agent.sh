# Sourced by the user's configuration process. No privileged code from the app
# bundle is ever launched. Only fixed system commands may request elevation.
DOMAIN="gui/$UID"
LABEL=com.alessia.hp-m1132.agent
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
STATE_BASE="$HOME/Library/Application Support/HP M1132 Driver"
BASE="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$BASE/bin/hp-m1132-printer-app"
QUEUE_STATE="$BASE/bin/hp-m1132-queue-state"
STATE="$STATE_BASE/hp-m1132-printer-app.state"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
export CUPS_DATADIR="$BASE/Resources/cups"
export XDG_CONFIG_HOME="$STATE_BASE"
unset SNAP_COMMON M1132_FOO2ZJS_NETWORK M1132_FOO2ZJS_USB CUPS_SERVER
umask 077

agent_loaded() {
  /bin/launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1
}

check_port() {
  local n
  for n in 1 2 3 4 5; do
    if ! /usr/bin/nc -z -G 1 localhost 8132 >/dev/null 2>&1; then return 0; fi
    /bin/sleep 0.2
  done
  echo 'Порт 8132 занят другой службой или другим пользователем.' >&2
  return 69
}

register_agent() {
  # A previous bootout can finish asynchronously. A successful registration
  # can also race another launchd load. Never force-enable a disabled service.
  local n err="" code=0
  for n in 1 2 3 4; do
    if agent_loaded; then return 0; fi
    if err="$(/bin/launchctl bootstrap "$DOMAIN" "$PLIST" 2>&1)"; then
      return 0
    else
      code=$?
    fi
    /bin/sleep 0.35
  done
  if agent_loaded; then return 0; fi
  printf 'launchctl bootstrap %s (код %d)\n' "$DOMAIN" "$code" >&2
  printf '%s\n' "$err" | /usr/bin/grep -v 're-running the command as root' >&2 || true
  /bin/launchctl print-disabled "$DOMAIN" 2>/dev/null | /usr/bin/grep -F "$LABEL" >&2 || true
  /usr/bin/stat -f 'plist uid=%u mode=%Lp' "$PLIST" >&2 || true
  return 81
}

prepare_agent() {
  local pending
  [[ "$BASE" != /Volumes/* && "$BASE" != *"/AppTranslocation/"* ]] || {
    echo 'Перенесите приложение в «Программы» и откройте его оттуда.' >&2
    return 66
  }
  mkdir -p "$STATE_BASE/spool" "$STATE_BASE/lib"
  chmod 700 "$STATE_BASE" "$STATE_BASE/spool" "$STATE_BASE/lib"
  cd "$STATE_BASE"
  if /bin/launchctl print system/com.alessia.hp-m1132-printer-app >/dev/null 2>&1; then
    echo 'Сначала отключите прежнюю системную службу.' >&2
    return 80
  fi
  /bin/cp "$BASE/hp-m1132-printer-app.conf" "$STATE_BASE/hp-m1132-printer-app.conf"
  if [[ "$SESSION" == 1 ]]; then
    if agent_loaded; then
      echo 'Фоновая служба уже зарегистрирована. Повторите обычную настройку.' >&2
      return 69
    fi
    check_port
    return 0
  fi
  mkdir -p "$HOME/Library/LaunchAgents" || return 81
  pending="$(/usr/bin/mktemp "$HOME/Library/LaunchAgents/.m1132.XXXXXXXX")" || return 81
  PENDING_PLIST="$pending"
  /bin/cat "$BASE/agent.plist" > "$pending"
  /usr/bin/plutil -insert ProgramArguments.0 -string "$BIN" "$pending"
  /usr/bin/plutil -replace WorkingDirectory -string "$STATE_BASE" "$pending"
  /usr/bin/plutil -replace EnvironmentVariables.XDG_CONFIG_HOME -string "$STATE_BASE" "$pending"
  /usr/bin/plutil -replace EnvironmentVariables.CUPS_DATADIR -string "$CUPS_DATADIR" "$pending"
  /usr/bin/plutil -insert StandardErrorPath -string "$STATE_BASE/agent.log" "$pending"
  /usr/bin/plutil -insert StandardOutPath -string "$STATE_BASE/agent.log" "$pending"
  /usr/bin/plutil -lint "$pending" >/dev/null
  /bin/chmod 600 "$pending"
  if agent_loaded; then
    if /usr/bin/cmp -s "$pending" "$PLIST"; then
      /bin/rm -f "$pending"
      PENDING_PLIST=""
      return 0
    fi
    all_idle
    /bin/launchctl bootout "$DOMAIN/$LABEL"
  fi
  check_port
  /bin/mv -f "$pending" "$PLIST" || return 81
  PENDING_PLIST=""
  register_agent
}

queue_state() {
  "$QUEUE_STATE" --queue "$MAC_QUEUE"
}

admin_queue() {
  local operation="$1" err
  shift
  if err=$(/usr/sbin/lpadmin "$@" 2>&1 </dev/null); then return 0; fi
  local current
  current="$(queue_state)" || return 73
  if [[ "$operation" == create && "$current" != missing ]]; then echo "$err" >&2; return 73; fi
  if [[ "$operation" != create && "$current" == missing ]]; then return 73; fi
  /usr/bin/osascript -e 'on run argv
    set cmd to "/usr/sbin/lpadmin"
    repeat with arg in argv
      set cmd to cmd & " " & quoted form of (contents of arg)
    end repeat
    do shell script cmd with administrator privileges
  end run' -- "$@"
}

create_queue() {
  admin_queue create -p "$MAC_QUEUE" -D "$DISPLAY_NAME" -v "$MAC_URI" -m everywhere -o printer-is-shared=false -E
}

# Preserve all generated IPP Everywhere filters and media capabilities.
install_icon() {
  local ppd="/etc/cups/ppd/$MAC_QUEUE.ppd" icon="${BASE%/*}/Printer.icns"
  [[ -r "$ppd" && -r "$icon" ]] || return 0
  [[ "$icon" != *'"'* && "$icon" != *$'\n'* && "$icon" != *'\'* ]] || return 1
  /usr/bin/grep -Fqx "*APPrinterIconPath: \"$icon\"" "$ppd" && return 0
  /usr/bin/sed '/^\*APPrinterIconPath:/d' "$ppd" > "$LOCK/icon.ppd" || return 1
  printf '\n*APPrinterIconPath: "%s"\n' "$icon" >> "$LOCK/icon.ppd" || return 1
  /usr/sbin/lpadmin -p "$MAC_QUEUE" -P "$LOCK/icon.ppd" </dev/null
}
