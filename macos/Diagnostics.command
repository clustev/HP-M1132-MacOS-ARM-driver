#!/bin/bash
set +e
BIN="/Library/PrinterApplications/HP-M1132/bin/hp-m1132-printer-app"
BASE="/Library/PrinterApplications/HP-M1132"
STATE_BASE="/Library/Application Support/HP-M1132-Printer-App"
STATE="$STATE_BASE/lib/hp-m1132-printer-app.state"
CONF="$STATE_BASE/hp-m1132-printer-app.conf"
LABEL="com.alessia.hp-m1132-printer-app"

echo "=== HP M1132 Driver diagnostics ==="
date
echo

echo "-- installed version --"
[[ -x "$BIN" ]] && "$BIN" --version 2>&1 || echo "Binary is not installed."
echo

echo "-- launchd --"
launchctl print "system/$LABEL" 2>&1 | sed -n '1,120p'
echo

echo "-- listener / exposure --"
LISTEN="$(lsof -nP -iTCP:8132 -sTCP:LISTEN 2>&1)"
printf '%s\n' "$LISTEN"
if ! printf '%s\n' "$LISTEN" | awk 'NR>1 && $0 ~ /LISTEN/ {found=1} END {exit found ? 0 : 1}'; then
  echo "ERROR: port 8132 has no TCP listener."
elif printf '%s\n' "$LISTEN" | awk 'NR>1 && $0 ~ /LISTEN/ && $0 !~ /127\.0\.0\.1:8132|\[::1\]:8132/ {bad=1} END {exit bad ? 0 : 1}'; then
  echo "ERROR: port 8132 appears to have a non-loopback listener."
else
  echo "listener exposure: loopback-only (expected)"
fi
echo

echo "-- PAPPL config/state --"
cat "$CONF" 2>&1 || true
if [[ ! -x "$STATE_BASE/lib" ]]; then
  echo "Root access required to read the PAPPL state. Checking via sudo."
  sudo /usr/bin/stat -f '%Su:%Sg %Lp %z bytes %N' "$STATE" || echo "State check failed."
elif [[ -f "$STATE" ]]; then
  stat -f '%Su:%Sg %Lp %z bytes %N' "$STATE" 2>&1 || ls -l "$STATE"
else
  echo "WARNING: persistent root PAPPL state is missing."
fi
for rb in "$STATE".rollback.*; do
  [[ -e "$rb" ]] && echo "WARNING: interrupted-transaction snapshot: $rb"
done
for stale in \
  "$STATE_BASE/hp-m1132-printer-app.state" \
  "/Library/Application Support/hp-m1132-printer-app.state" \
  "/var/root/Library/Application Support/hp-m1132-printer-app.state" \
  "/tmp/hp-m1132-printer-app0.state"
do
  [[ -e "$stale" ]] && echo "stale legacy state: $stale"
done
echo

echo "-- macOS queue --"
lpstat -v HP_M1132_Native 2>&1 || true
lpstat -l -p HP_M1132_Native 2>&1 || true
lpoptions -p HP_M1132_Native 2>&1 || true
echo

echo "-- PAPPL printers/jobs/devices --"
if [[ -x "$BIN" ]]; then
  export PATH="$BASE/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  export CUPS_DATADIR="$BASE/Resources/cups"
  export XDG_CONFIG_HOME="$STATE_BASE"
  export M1132_FOO2ZJS_NETWORK="$BASE/Resources/bin/foo2zjs-network"
  export M1132_FOO2ZJS_USB="$BASE/Resources/bin/foo2zjs-usb"
  "$BIN" printers 2>&1 || true
  "$BIN" status -d HP_M1132 2>&1 || true
  echo "Jobs:"
  "$BIN" jobs -d HP_M1132 2>&1 || true
  echo
  echo "Available physical devices:"
  sudo env \
    PATH="$PATH" \
    CUPS_DATADIR="$CUPS_DATADIR" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    M1132_FOO2ZJS_NETWORK="$M1132_FOO2ZJS_NETWORK" \
    M1132_FOO2ZJS_USB="$M1132_FOO2ZJS_USB" \
    "$BIN" devices -o verbose 2>&1 || true
fi
echo

echo "-- Windows SMB --"
if [[ -x /usr/libexec/cups/backend/smb ]]; then
  echo "macOS SMB backend available"
else
  echo "SMB backend unavailable. USB and RAW are unaffected."
fi
echo "-- encoder separation --"
if [[ -x "$BASE/Resources/bin/foo2zjs-network" ]]; then
  if strings "$BASE/Resources/bin/foo2zjs-network" | grep -Eq '@PJL (INFO STATUS|USTATUS )'; then
    echo "ERROR: network encoder contains backchannel requests"
  else
    echo "network encoder: status/backchannel requests absent (expected)"
  fi
fi
if [[ -x "$BASE/Resources/bin/foo2zjs-usb" ]]; then
  if strings "$BASE/Resources/bin/foo2zjs-usb" | grep -q '@PJL USTATUS DEVICE = ON'; then
    echo "USB encoder: status/backchannel requests present (expected)"
  else
    echo "ERROR: USB encoder lost expected status/backchannel requests"
  fi
fi
echo

echo "-- main Mach-O dependencies --"
[[ -x "$BIN" ]] && otool -L "$BIN" 2>&1 || true
echo

echo "-- recent log --"
sudo tail -n 160 /Library/Logs/HP-M1132-Printer-App.log 2>&1 || true
echo
echo "Done."
read -r -p "Press Enter to close..." _
