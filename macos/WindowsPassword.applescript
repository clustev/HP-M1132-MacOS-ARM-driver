on run argv
  set targetName to item 1 of argv
  set winAccount to item 2 of argv
  tell current application
    activate
    set passDialog to display dialog "Пароль Windows для " & winAccount & return & targetName default answer "" with hidden answer buttons {"Отмена", "Сохранить"} default button "Сохранить" cancel button "Отмена" with title "HP M1132 Driver • Windows"
    return text returned of passDialog
  end tell
end run
