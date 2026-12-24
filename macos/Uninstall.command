#!/bin/bash
set -euo pipefail
LABEL=com.alessia.hp-m1132-printer-app
sudo /usr/sbin/lpadmin -x HP_M1132_Native >/dev/null 2>&1 || true
BIN="/Library/PrinterApplications/HP-M1132/bin/hp-m1132-printer-app"
if [[ -x "$BIN" ]]; then
  sudo /bin/bash -c '
    set -e
    for marker in "/Library/Application Support/HP-M1132-Printer-App/lib/smb-profiles"/*; do
      [[ -f "$marker" && ! -L "$marker" ]] || continue
      "$1" --smb-remove "${marker##*/}"
      /bin/rm -f "$marker"
    done
  ' cleanup "$BIN"
  sudo env XDG_CONFIG_HOME="/Library/Application Support/HP-M1132-Printer-App" \
    "$BIN" delete -d HP_M1132 >/dev/null 2>&1 || true
fi
sudo launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
sudo rm -f "/Library/LaunchDaemons/$LABEL.plist"
sudo rm -rf "/Library/PrinterApplications/HP-M1132" "/Library/Application Support/HP-M1132-Printer-App" "/Applications/HP M1132 Driver.app" "/Applications/HP M1132 Setup.app"
sudo rm -f "/Library/Application Support/hp-m1132-printer-app.conf" "/Library/Application Support/hp-m1132-printer-app.state" "/var/root/Library/Application Support/hp-m1132-printer-app.state" "/tmp/hp-m1132-printer-app0.state" "/Library/Logs/HP-M1132-Printer-App.log"
echo "HP M1132 Driver removed."
read -r -p "Press Enter to close..." _
