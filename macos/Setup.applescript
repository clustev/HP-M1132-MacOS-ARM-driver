on run
  set installedBin to "/Library/PrinterApplications/HP-M1132/bin/hp-m1132-printer-app"
  try
    do shell script "test -x " & quoted form of installedBin
  on error
    display dialog "Сначала установи HP-M1132-Printer-Application.pkg." buttons {"OK"} default button 1 with icon stop
    return
  end try

  set modeDialog to display dialog "Как подключён HP LaserJet M1132?" buttons {"Отмена", "RAW 9100", "USB напрямую"} default button "USB напрямую" cancel button "Отмена" with title "HP M1132 Printer Application"
  set modeChoice to button returned of modeDialog

  set envPrefix to "export PATH='/Library/PrinterApplications/HP-M1132/bin:/usr/bin:/bin:/usr/sbin:/sbin'; " & ¬
    "export CUPS_DATADIR='/Library/PrinterApplications/HP-M1132/Resources/cups'; " & ¬
    "export XDG_CONFIG_HOME='/Library/Application Support/HP-M1132-Printer-App'; " & ¬
    "BIN='/Library/PrinterApplications/HP-M1132/bin/hp-m1132-printer-app'; "

  set startService to envPrefix & ¬
    "if ! /usr/bin/nc -z localhost 8132 >/dev/null 2>&1; then /bin/launchctl kickstart system/com.alessia.hp-m1132-printer-app; fi; " & ¬
    "i=0; while ! /usr/bin/nc -z localhost 8132 >/dev/null 2>&1; do i=$((i+1)); [ $i -ge 40 ] && { echo 'PAPPL service did not open localhost:8132' >&2; exit 70; }; /bin/sleep 0.25; done; "

  if modeChoice is "USB напрямую" then
    try
      set usbListing to do shell script (startService & "$BIN devices -o verbose | /usr/bin/awk 'index($0, \"usb://\") == 1 { u=$0; next } /^[^[:space:]]/ { u=\"\" } /M1132/ && u != \"\" { print u; u=\"\" }'") with administrator privileges
    on error errText number errNum
      display dialog "Не удалось опросить USB-устройства через PAPPL. Код " & errNum & return & errText buttons {"OK"} default button 1 with icon stop
      return
    end try

    if usbListing is "" then
      display dialog "HP LaserJet M1132 по USB не найден. Подключи его напрямую к Mac, включи принтер и повтори." buttons {"OK"} default button 1 with icon caution
      return
    end if

    set usbURIs to paragraphs of usbListing
    if (count of usbURIs) is 1 then
      set physicalURI to item 1 of usbURIs
    else
      set picked to choose from list usbURIs with prompt "Найдено несколько USB M1132. Выбери нужный:" with title "HP M1132 USB"
      if picked is false then return
      set physicalURI to item 1 of picked
    end if

    set locationText to "USB Direct"
    set modeInfo to "USB напрямую. Включены штатные USB GET_PORT_STATUS и исходные PJL INFO STATUS / USTATUS запросы foo2zjs."
  else
    set rawDialog to display dialog "IP-адрес или имя RAW print server. IPv6 указывай в квадратных скобках. Порт 9100 добавится автоматически." default answer "192.168.1.1" buttons {"Отмена", "Настроить"} default button "Настроить" cancel button "Отмена" with title "HP M1132 RAW 9100"
    set rawHost to text returned of rawDialog
    if rawHost is "" then return

    if rawHost contains " " or rawHost contains tab or rawHost contains return or rawHost contains linefeed then
      display dialog "В адресе RAW print server не должно быть пробелов или переводов строк." buttons {"OK"} default button 1 with icon stop
      return
    end if

    if rawHost contains ":" then
      if rawHost starts with "[" and rawHost ends with "]" then
        if (count characters of rawHost) < 3 then
          display dialog "Некорректный IPv6-адрес." buttons {"OK"} default button 1 with icon stop
          return
        end if
        set probeHost to text 2 thru -2 of rawHost
      else
        display dialog "Порт указывать не нужно. Для IPv4/имени введи только адрес, например 192.168.77.200. IPv6 вводи как [fd00::1]." buttons {"OK"} default button 1 with icon stop
        return
      end if
    else
      if rawHost starts with "[" or rawHost ends with "]" then
        display dialog "Некорректные квадратные скобки в адресе." buttons {"OK"} default button 1 with icon stop
        return
      end if
      set probeHost to rawHost
    end if

    try
      do shell script "/usr/bin/nc -z -G 2 " & quoted form of probeHost & " 9100"
    on error
      set warningDialog to display dialog "TCP/9100 сейчас не отвечает. Настроить всё равно?" buttons {"Отмена", "Всё равно"} default button "Отмена" cancel button "Отмена" with icon caution
      if button returned of warningDialog is not "Всё равно" then return
    end try

    set uriHost to probeHost
    if probeHost contains ":" then set uriHost to "[" & probeHost & "]"
    set physicalURI to "m1132raw://" & uriHost & ":9100"
    set locationText to "RAW print server"
    set modeInfo to "RAW 9100 через print server. Транспорт строго write-only, а PJL INFO STATUS / USTATUS удалены только из сетевого encoder-а."
  end if

  set helper to "/Library/PrinterApplications/HP-M1132/bin/hp-m1132-configure"
  set cmd to quoted form of helper & " " & quoted form of physicalURI & " " & quoted form of locationText

  try
    do shell script cmd with administrator privileges
    set doneDialog to display dialog "Готово. В macOS появился HP LaserJet M1132 Native." & return & return & "Физический транспорт: " & physicalURI & return & "PAPPL: http://localhost:8132/" & return & return & modeInfo buttons {"Открыть управление", "Закрыть"} default button "Закрыть" with title "HP M1132"
    if button returned of doneDialog is "Открыть управление" then open location "http://localhost:8132/"
  on error errText number errNum
    display dialog "Настройка не закончилась. Код " & errNum & return & errText buttons {"OK"} default button 1 with icon stop
  end try
end run
