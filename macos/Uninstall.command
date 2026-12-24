#!/bin/bash
set -eu
APP="/Applications/HP M1132 Driver.app"
LABEL="com.alessia.hp-m1132.agent"
STATE="$HOME/Library/Application Support/HP M1132 Driver"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
[[ -f "$PLIST" ]] || { echo "No user agent installed"; exit 1; }
BIN="$(/usr/bin/plutil -extract ProgramArguments.0 raw "$PLIST")"
[[ "$BIN" == *"/HP M1132 Driver.app/Contents/Resources/Engine/bin/hp-m1132-printer-app" ]] || exit 1
[[ -x "$BIN" ]] || exit 1
read -r -p "Remove the HP M1132 queue, this user's agent, profiles and state? Type YES: " answer
[[ "$answer" == YES ]] || exit 0
queue="$("${BIN%/*}/hp-m1132-queue-state")"
if [[ "$queue" != missing ]]; then
  [[ -z "$(lpstat -o HP_M1132_Native)" ]] || { echo "Wait for printing to finish."; exit 1; }
  /usr/sbin/lpadmin -x HP_M1132_Native
fi
launchctl bootout "gui/$UID/$LABEL" || ! launchctl print "gui/$UID/$LABEL" >/dev/null 2>&1
for marker in "$STATE/lib/smb-profiles"/*; do
  [[ -f "$marker" ]] || continue
  "$BIN" --smb-remove "${marker##*/}"
done
rm -f "$PLIST"
rm -rf "$STATE"
echo "Move HP M1132 Driver.app to Trash."
