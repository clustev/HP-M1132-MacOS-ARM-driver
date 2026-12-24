# HP M1132 Driver · 0.15.0-alpha15

HP LaserJet Professional M1132 MFP · macOS 13+ · Apple Silicon · печать и сканирование

## Управление принтерами

На каждой вкладке можно выбрать существующий принтер или «Добавить принтер…». Кнопка «Настроить» сохраняет параметры выбранной очереди. При совпадении подключения приложение предложит обновить существующую запись. Для переименования прежней Native откройте её вкладку и обновите настройки. Старый системный идентификатор сохранится.

Пробная страница и меню «…» относятся к выбранной очереди. Через меню можно удалить принтер или сделать его основным для пользователя. Значок задаётся в PPD при наличии прав на изменение очереди и может кэшироваться macOS. При выходе из сна приложение проверяет службу, пока окно открыто. Фоновая служба запускается через launchd с KeepAlive. Проверка Windows до печати охватывает адрес и порт 445, авторизация происходит при печати.

Для удаления всех очередей драйвера, его службы и профилей используйте шестерёнку → «Удалить драйвер…».

## Сканирование по USB

Подключите МФУ по USB, откройте вкладку USB и включите «Включить сканирование». Служба работает в пользовательском LaunchAgent и автоматически запускается или останавливается при подключении и отключении МФУ. eSCL/AirScan публикует сканер как **HP LaserJet M1132 MFP USB** для ImageCaptureCore, «Захвата изображений» и «Просмотра». Служба поддерживает RGB, оттенки серого и чёрно-белый режимы, 150/300/600 DPI, JPEG, PNG и PDF. На физическом МФУ проверены цветной скан 150 DPI через ImageCaptureCore, grayscale 300 DPI и black-and-white 600 DPI через eSCL.

На Mac, где уже установлен старый HP M1130/M1210 Scanner module, macOS может показать и его USB-запись, и новую AirScan-запись. Приложение не отключает системный компонент автоматически. На проверенном устройстве подтверждены ARM64-сборка, настоящее цветное сканирование A4 при 150 DPI и печать тестового задания после него. macOS 28 ещё не проверена.

## Установка

1. Скачайте DMG из GitHub Releases. Откройте образ и перетащите HP M1132 Driver.app в «Программы». Копия также может находиться в личной папке ~/Applications. Не запускайте настройку с образа.
2. Запустите приложение из постоянной папки. Оно подписано локально (ad hoc), без Developer ID и нотариального заверения Apple. macOS может заблокировать первый запуск.
3. Выберите способ подключения и нажмите «Добавить». Разрешите фоновую работу и доступ к локальной сети, если macOS спросит.
4. Нажмите «Пробная страница». Для печати из приложений выберите **HP LaserJet M1132 USB**, **HP LaserJet M1132 RAW** или **HP LaserJet M1132 (имя компьютера или IP)**. Кнопка с кардиограммой открывает диагностику. Перед передачей журнала проверьте его на имена документов, адреса и логины.

## Обновление до alpha15

Закройте предыдущую версию, замените приложение в «Программах» и откройте его. Очереди печати сохраняются. Чтобы сканировать, включите службу во вкладке USB. В режимах RAW и Windows настройка проверяет соединение с указанным сервером без отправки документа. При выборе «Настроить всё равно» для недоступного сервера проверка службы пропускается. macOS может запросить доступ к локальной сети для печати или обнаружения AirScan.

Кнопка «Пробная страница» отправляет один лист A4 напрямую в локальную службу IPP одним запросом Print-Job. При временной недоступности принтера служба может повторить подключение в рамках того же задания. Если подтверждение не пришло, перед повтором проверьте журнал. Обычная печать из приложений проходит через очередь macOS с выбранными пользователем настройками.

## Если фоновая служба не запускается

При переходе с alpha9 закройте приложение, замените его в «Программах» и нажмите «Настроить». Служба повторит регистрацию и проверит наличие старого демона. Не запускайте приложение через sudo.

Если macOS по-прежнему отклоняет регистрацию, нажмите «Печатать в приложении». Окно можно свернуть. Дождитесь окончания печати перед закрытием. При следующем открытии приложение попробует восстановить сеанс. Диагностика показывает сведения об отказе регистрации отдельно от состояния очереди. Для возврата к фоновой печати разрешите работу в фоне в настройках macOS, если она отключена, и заново откройте приложение.

## Переход с alpha8

Дождитесь окончания печати и закройте старое приложение. Замените его в «Программах», заново укажите параметры подключения и подтвердите переход. Запрос администратора отключает старый LaunchDaemon для всего Mac. Старая конфигурация и системные ключи остаются на диске для возврата к предыдущей версии. Пароли Windows нужно ввести заново. Существующая очередь с правильным URI сохраняется, приостановленная очередь останется на паузе. Создание новой очереди может потребовать отдельного подтверждения.

Зарегистрированный фоновый агент работает в сеансе одного пользователя и переживает закрытие окна. Он не обслуживает задания после выхода из учётной записи. Очередь CUPS общая для Mac. На многопользовательском Mac доступные ей задания могут использовать подключение и профиль Windows владельца агента. Не запускайте несколько экземпляров агента в разных сеансах. При неудачном переходе повторите настройку. Для возврата к alpha8 сначала остановите и удалите агент alpha9 через macos/Uninstall.command из исходников, затем заново установите и настройте PKG alpha8.

## Подключение

- **RAW TCP** — адрес сервера и порт 1–65535 (по умолчанию 9100). Для IPv6 используйте квадратные скобки. Это односторонняя передача, физическое завершение печати определяет сам принтер.
- **USB** — откройте вкладку USB и подключите МФУ. При необходимости нажмите «Найти принтер».
- **Windows** — для \\PC01\HP1132 укажите PC01 и HP1132 в отдельных полях. Используйте логин с правом печати и пароль Windows либо разрешённый на сервере гостевой доступ. Профиль хранится в Связке ключей текущего пользователя. Сервер должен принимать готовые RAW-задания. При смене неподписанной Developer ID сборки может понадобиться повторная настройка.

## Служба и удаление

- ~/Library/LaunchAgents/com.alessia.hp-m1132.agent.plist
- ~/Library/LaunchAgents/com.alessia.hp-m1132.scanner.plist — создаётся при включении сканирования
- ~/Library/Application Support/HP M1132 Driver/driver.log
- ~/Library/Application Support/HP M1132 Driver/scanner.log
- Локальный IPP-сервис на localhost:8132. Состояние очереди в приложении не подтверждает физическую доступность устройства.
- Локальный AirScan listener привязан к 127.0.0.1; служба сканера работает только при включённой настройке и подключённом USB МФУ.
- Перед удалением приложения запустите macos/Uninstall.command из исходников, если требуется удалить очередь, регистрацию агента, его файлы и профили. Для копии вне /Applications путь определяется по plist.

## Build and verification

Run ./scripts/build-macos.sh on Apple Silicon with Xcode Command Line Tools and Homebrew. The build produces a self-contained app and compressed disk image in dist/. Build and Install.command opens that image. CI checks the copied bundle after detaching the volume and exercises the native eSCL service through ImageCaptureCore. Physical USB scan quality, a real SMB share and interactive migration prompts require hardware/manual verification.

## Data paths

### Windows printer share

PAPPL converts raster jobs with the network encoder. The macOS CUPS SMB backend reads the complete ZjStream on stdin and receives credentials via its private AUTH_USERNAME and AUTH_PASSWORD environment. The PAPPL device URI contains only an opaque profile identifier. No second user-facing queue or third-party SMB client is required. The Windows queue must accept RAW print data. A successful backend exit indicates submission, not physical completion. Check the Windows queue before retrying an interrupted job. USB scanning uses a separate native eSCL service and does not change the print transport.


### RAW print server

`macOS -> IPP Everywhere -> PAPPL -> 1-bit 1200x600 raster -> foo2zjs-network -> ZjStream -> m1132raw://router:PORT -> print server -> M1132`

`m1132raw://` is intentionally one-way. It has only `open`, `write`, and `close` callbacks. Its dedicated encoder has HP Pro `PJL INFO STATUS` / `USTATUS` requests removed.

### USB Direct

`macOS -> IPP Everywhere -> PAPPL -> 1-bit 1200x600 raster -> foo2zjs-usb -> ZjStream -> PAPPL libusb backend -> M1132`

USB Direct deliberately keeps bidirectional behavior:

- PAPPL is built with `--enable-libusb`;
- the standard PAPPL `usb://` backend provides USB read/write/status support;
- the driver installs a USB-only `status_cb` that calls the USB printer-class `GET_PORT_STATUS` path when the printer is idle;
- `foo2zjs-usb` is built from the pristine pinned source, so the original `PJL INFO STATUS` and `PJL USTATUS ...` commands remain in the job stream;
- USB PJL replies are drained after each job using a locally patched short bulk-IN timeout (150ms), so keeping USTATUS enabled does not leave unread backchannel data or add a 10-second idle wait.

The USB status behavior is **not** shared with RAW mode.

## Runtime design

There is no HP binary driver, PPD, classic CUPS filter, or Ghostscript in the runtime path.

The package contains two foo2zjs encoders built from the same pinned source snapshot:

- `foo2zjs-network` — status/backchannel requests removed;
- `foo2zjs-usb` — pristine upstream status/backchannel behavior preserved.

The Printer Application selects the encoder from the physical device URI for each job.

## Supported printing features

- normal macOS driverless printer (`-m everywhere`)
- local PAPPL/IPP Everywhere service on port 8132
- normal macOS application jobs are converted by the macOS Everywhere queue to PWG Raster before entering PAPPL
- direct PDF submission to the PAPPL endpoint is intentionally **not advertised** in the PAPPL 1.4.x build; the unused bundled `ipptransform` helper from alpha2 was removed
- A4, A5, A6, B5, Letter, Legal, Executive, DL, C5, #10 and Monarch envelope
- 1200x600 monochrome raster
- Normal and Draft (`foo2zjs -t`)
- print darkness mapped to foo2zjs density 1..5
- Auto/tray/manual/envelope source mapping
- stationery, letterhead, cardstock, labels, envelope, transparency and recycled media
- multi-page jobs encoded as one ZjStream document
- blue-noise dithering for grayscale-to-1-bit conversion
- encoder watchdog, SIGPIPE protection and temporary-file cleanup
- local PAPPL web UI at `http://localhost:8132/`

## Build-time safety checks

The build intentionally verifies the transport split:

- the USB encoder must still contain `@PJL USTATUS DEVICE = ON`;
- the network encoder must contain no `@PJL INFO STATUS` or `@PJL USTATUS` requests;
- both encoders generate a non-empty test ZjStream;
- the USB smoke ZjStream must retain status requests;
- the network smoke ZjStream must not contain them;
- PAPPL callback/API syntax is checked against the 1.4.x public API contract;
- ASan/UBSan unit tests, GCC `-fanalyzer`, and Clang strict syntax checks run before the macOS build;
- RAW transport registration is checked to ensure no read/status/supplies callback was accidentally added.

