#!/bin/bash
BASE="$HOME/Library/Application Support/HP M1132 Driver"
launchctl print "gui/$UID/com.alessia.hp-m1132.agent" | grep 'state ='
for path in "$BASE"/lib/queues/HP_M1132_* "$BASE/lib/queues/HP_M1132_Native"; do
  name="${path##*/}"
  [[ "$name" != *'*'* ]] || continue
  lpstat -l -p "$name"
  lpstat -o "$name"
done
tail -n 100 "$BASE/driver.log"
SCANNER="/Applications/HP M1132 Driver.app/Contents/Resources/Engine/bin/hp-m1132-scanner"
if [[ -x "$SCANNER" ]]; then
  echo "Scanner:"
  "$SCANNER" status
  tail -n 40 "$BASE/scanner.log"
fi
