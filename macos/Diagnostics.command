#!/bin/bash
BASE="$HOME/Library/Application Support/HP M1132 Driver"
launchctl print "gui/$UID/com.alessia.hp-m1132.agent" | grep 'state ='
lpstat -l -p HP_M1132_Native
lpstat -o HP_M1132_Native
tail -n 100 "$BASE/driver.log"
