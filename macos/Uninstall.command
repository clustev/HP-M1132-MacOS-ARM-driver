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
read -r -p "Remove all HP M1132 driver queues, this user's agent, profiles and state? Type YES: " answer
[[ "$answer" == YES ]] || exit 0
SCANNER="/Applications/HP M1132 Driver.app/Contents/Resources/Engine/bin/hp-m1132-scanner"
if [[ -x "$SCANNER" ]]; then "$SCANNER" disable; fi
"${BIN%/*}/hp-m1132-configure" --purge
echo "Move HP M1132 Driver.app to Trash."
