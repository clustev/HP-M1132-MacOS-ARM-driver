#!/bin/bash
BASE="$HOME/Library/Application Support/HP M1132 Driver"
launchctl print "gui/$UID/com.alessia.hp-m1132.agent" | grep 'state ='
for path in "$BASE"/lib/queues/HP_M1132_*; do
  name="${path##*/}"
  [[ "$name" != *'*'* ]] || continue
  lpstat -l -p "$name"
  lpstat -o "$name"
done
tail -n 100 "$BASE/driver.log"
SCANNER="/Applications/HP M1132 Driver.app/Contents/Resources/Engine/bin/hp-m1132-scanner"
if watcher="$(/usr/bin/plutil -extract ProgramArguments.0 raw "$HOME/Library/LaunchAgents/com.alessia.hp-m1132.scanner.plist" 2>/dev/null)"; then
  SCANNER="${watcher%/*}/hp-m1132-scanner"
fi
if [[ -x "$SCANNER" ]]; then
  echo "Scanner:"
  "$SCANNER" status
  tail -n 40 "$BASE/scanner.log"
fi
