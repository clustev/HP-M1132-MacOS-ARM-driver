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
