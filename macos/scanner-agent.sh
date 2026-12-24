#!/bin/bash
set -euo pipefail

DOMAIN="gui/$UID"
LABEL="com.alessia.hp-m1132.scanner"
BASE="$(cd "$(dirname "$0")/.." && pwd)"
STATE="$HOME/Library/Application Support/HP M1132 Driver"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
TEMPLATE="$BASE/scanner-agent.plist"
WATCHER="$BASE/bin/m1132-usb-watcher"
SERVICE="$BASE/bin/m1132-escl"
URL="http://127.0.0.1:18132/eSCL/ScannerStatus"
LEGACY_SCANNER="/Library/Image Capture/Devices/HP M1130_M1210 Scanner.app"

loaded() { /bin/launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; }
usb_present() { /usr/sbin/ioreg -p IOUSB -l -w 0 2>/dev/null | /usr/bin/grep -F 'HP LaserJet Professional M1132 MFP' >/dev/null; }

enable() {
  [[ "$BASE" != /Volumes/* && "$BASE" != *"/AppTranslocation/"* ]] || {
    echo 'Move HP M1132 Driver.app to Applications before enabling scanner.' >&2
    return 66
  }
  [[ -x "$WATCHER" && -x "$SERVICE" && -f "$TEMPLATE" ]] || {
    echo 'Native scanner resources are missing.' >&2
    return 66
  }
  /bin/mkdir -p "$STATE" "$HOME/Library/LaunchAgents"
  /bin/chmod 700 "$STATE"
  local pending
  pending="$(/usr/bin/mktemp "$HOME/Library/LaunchAgents/.m1132-scanner.XXXXXXXX")"
  /bin/cp "$TEMPLATE" "$pending"
  /usr/bin/plutil -replace ProgramArguments.0 -string "$WATCHER" "$pending"
  /usr/bin/plutil -replace ProgramArguments.1 -string "$SERVICE" "$pending"
  /usr/bin/plutil -replace WorkingDirectory -string "$STATE" "$pending"
  /usr/bin/plutil -replace StandardErrorPath -string "$STATE/scanner.log" "$pending"
  /usr/bin/plutil -replace StandardOutPath -string "$STATE/scanner.log" "$pending"
  /usr/bin/plutil -lint "$pending" >/dev/null
  /bin/chmod 600 "$pending"
  if loaded; then
    if /usr/bin/cmp -s "$pending" "$PLIST"; then
      /bin/rm -f "$pending"
      echo "enabled"
      return 0
    fi
    /bin/launchctl bootout "$DOMAIN/$LABEL"
  fi
  /bin/mv -f "$pending" "$PLIST"
  if /bin/launchctl bootstrap "$DOMAIN" "$PLIST"; then
    echo "enabled"
  else
    /bin/rm -f "$PLIST"
    return 1
  fi
}

disable() {
  if loaded; then /bin/launchctl bootout "$DOMAIN/$LABEL"; fi
  /bin/rm -f "$PLIST"
  echo "disabled"
}

status() {
  if ! loaded; then echo "stopped"; return 0; fi
  local response
  if response="$(/usr/bin/curl -q --noproxy '*' -fsS --max-time 2 "$URL" 2>/dev/null)"; then
    if [[ "$response" == *"<pwg:State>Processing</pwg:State>"* ]]; then
      echo "scanning"
    elif [[ "$response" == *"<pwg:State>Idle</pwg:State>"* ]]; then
      echo "ready"
    else
      echo "error"
      return 1
    fi
  elif /usr/bin/tail -n 1 "$STATE/scanner.log" 2>/dev/null | /usr/bin/grep -E 'restart limit reached|could not start|watcher failed' >/dev/null; then
    echo "error"
    return 1
  elif usb_present; then
    echo "starting"
  else
    echo "disconnected"
  fi
}

restart() {
  if loaded; then
    /bin/launchctl kickstart -k "$DOMAIN/$LABEL"
  elif [[ -f "$PLIST" ]]; then
    /bin/launchctl bootstrap "$DOMAIN" "$PLIST"
  else
    echo "Enable scanner support first." >&2
    return 69
  fi
  echo "restarted"
}

case "${1:-status}" in
  enable) enable ;;
  disable) disable ;;
  restart) restart ;;
  status) status ;;
  legacy-module)
    if [[ -d "$LEGACY_SCANNER" ]]; then echo "present"; else echo "absent"; fi
    ;;
  *) echo "usage: hp-m1132-scanner {enable|disable|restart|status|legacy-module}" >&2; exit 64 ;;
esac
