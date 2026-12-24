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

prepare_agent() {
  local pending="$PLIST.new.$$"
  [[ "$BASE" != /Volumes/* && "$BASE" != *"/AppTranslocation/"* ]] || {
    echo 'Перенесите приложение в «Программы» и откройте его оттуда.' >&2
    return 66
  }
  mkdir -p "$STATE_BASE/spool" "$STATE_BASE/lib" "$HOME/Library/LaunchAgents"
  chmod 700 "$STATE_BASE" "$STATE_BASE/spool" "$STATE_BASE/lib"
  cd "$STATE_BASE"
  if [[ ! -e "$PLIST" ]] && /bin/launchctl print system/com.alessia.hp-m1132-printer-app >/dev/null 2>&1; then
    echo 'Сначала отключите прежнюю системную службу.' >&2
    return 80
  fi
  /bin/cp "$BASE/agent.plist" "$pending"
  /usr/bin/plutil -replace ProgramArguments.0 -string "$BIN" "$pending"
  /usr/bin/plutil -replace WorkingDirectory -string "$STATE_BASE" "$pending"
  /usr/bin/plutil -replace EnvironmentVariables.XDG_CONFIG_HOME -string "$STATE_BASE" "$pending"
  /usr/bin/plutil -replace EnvironmentVariables.CUPS_DATADIR -string "$CUPS_DATADIR" "$pending"
  /usr/bin/plutil -insert StandardErrorPath -string "$STATE_BASE/agent.log" "$pending"
  /usr/bin/plutil -insert StandardOutPath -string "$STATE_BASE/agent.log" "$pending"
  /usr/bin/plutil -lint "$pending" >/dev/null
  /bin/cp "$BASE/hp-m1132-printer-app.conf" "$STATE_BASE/hp-m1132-printer-app.conf"
  if ! /usr/bin/cmp -s "$pending" "$PLIST"; then
    if /bin/launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
      assert_idle
      /bin/launchctl bootout "$DOMAIN/$LABEL"
    fi
    /bin/mv -f "$pending" "$PLIST"
  else
    /bin/rm -f "$pending"
  fi
  if ! /bin/launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
    if /usr/bin/nc -z localhost 8132 >/dev/null 2>&1; then
      echo 'Порт 8132 занят другой службой или другим пользователем.' >&2
      return 69
    fi
    /bin/launchctl bootstrap "$DOMAIN" "$PLIST" || {
      echo 'Разрешите работу HP M1132 Driver в фоновом режиме в настройках macOS.' >&2
      return 69
    }
  fi
}

create_queue() {
  # Try the user's print administration rights first. Never pass user data,
  # a script path or any app executable to the privileged fallback.
  local err
  if err=$(/usr/sbin/lpadmin -p "$MAC_QUEUE" -D "HP LaserJet M1132 Native" \
      -v "$MAC_URI" -m everywhere -o printer-is-shared=false -E 2>&1 </dev/null); then
    return 0
  fi
  [[ "$("$QUEUE_STATE")" == missing ]] || { echo "$err" >&2; return 73; }
  /usr/bin/osascript -e 'do shell script "/usr/sbin/lpadmin -p HP_M1132_Native -D \"HP LaserJet M1132 Native\" -v ipp://localhost:8132/ipp/print/HP_M1132 -m everywhere -o printer-is-shared=false -E" with administrator privileges'
}
