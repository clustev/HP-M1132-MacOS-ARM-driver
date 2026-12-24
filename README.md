# HP M1132 Driver for macOS

Alpha 8 of a PPD-less Printer Application for **HP LaserJet Professional M1132 MFP** with three transport modes.

1. **RAW 9100 print server** for routers/legacy USB print servers.
2. **USB Direct** for the M1132 connected directly to the Mac.
3. **Windows SMB** for a shared Windows print queue.

## Подключение через Windows

1. В Windows открой свойства принтера → Доступ и разреши общий доступ. Запиши имя компьютера и имя общего ресурса. У нужной учётной записи должно быть разрешение «Печать».
2. На Mac установи HP-M1132-Driver-0.8.0-alpha8.pkg и открой «HP M1132 Driver» в Программах. Выбери «Windows (SMB)».
3. Для \\\\PC01\\HP1132 укажи сервер `PC01` и принтер `HP1132` в разных полях. Можно указать IPv4, DNS-имя или IPv6 в квадратных скобках.
4. Установи флажок «Без входа», если сервер уже разрешает такой доступ. Иначе введи имя пользователя, например `PC01\\ivan` или `DOMAIN\\ivan`. После авторизации администратора Mac появится отдельный запрос пароля Windows. Вводится пароль учётной записи Windows, PIN-код Windows Hello не подходит.
5. Напечатай одну пробную страницу на **HP LaserJet M1132 Native**. Вход и разрешение печати проверяются при отправке задания. Для смены пароля заново пройди настройку.

Профиль хранится в системной Связке ключей. Им пользуются все задания этой локальной очереди. Рекомендуется отдельная учётная запись с правом печати. При замене неподписанной Developer ID сборки может потребоваться повторная настройка. При отказе проверь доступность Windows по TCP 445, разрешения на печать, имя ресурса и журнал `/Library/Logs/HP-M1132-Printer-App.log`. Не отключай защиту Windows ради гостевого доступа.

## Data paths

### Windows printer share

PAPPL converts raster jobs with the network encoder. The macOS CUPS SMB backend reads the complete ZjStream on stdin and receives credentials via its private AUTH_USERNAME and AUTH_PASSWORD environment. The PAPPL device URI contains only an opaque profile identifier. No second user-facing queue or third-party SMB client is required. The Windows queue must accept RAW print data. A successful backend exit indicates submission, not physical completion. Check the Windows queue before retrying an interrupted job. Scanning is outside the driver scope.


### RAW print server

`macOS -> IPP Everywhere -> PAPPL -> 1-bit 1200x600 raster -> foo2zjs-network -> ZjStream -> m1132raw://router:9100 -> print server -> M1132`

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

## Build and install on macOS

Double-click:

`Build and Install.command`

Or run:

```sh
./scripts/build-macos.sh
sudo installer -pkg dist/HP-M1132-Driver-0.8.0-alpha8.pkg -target /
open "/Applications/HP M1132 Driver.app"
```

The builder pins libcups 3.0.2, PAPPL 1.4.12, libusb 1.0.30, OpenSSL 3.6.4 and the foo2zjs source snapshot. OpenSSL is built statically for arm64 with a macOS 13.0 deployment target, libcups D-Bus support is disabled, and PAPPL is explicitly built with USB support. PAPPL's optional JPEG/PNG input filters, PAM integration, and libcups' PDF RIP are disabled because the macOS-facing Everywhere queue already supplies PWG Raster. PAPPL's USB read callback is locally patched so an ordinary no-data bulk-IN timeout returns after 150ms instead of logging an error after 10 seconds.

It creates:

- `dist/HP-M1132-Driver-0.8.0-alpha8.pkg`
- `dist/HP M1132 Driver.app`
- `dist/Uninstall HP M1132.command`
- `dist/Diagnostics HP M1132.command`

## Setup

The SwiftUI setup app keeps text input and mode changes local. Device discovery, address checks and setup run in the background only on request. Launch **HP M1132 Driver.app** and choose USB, RAW 9100 or Windows (SMB).

### USB напрямую

Click **Найти принтер**, select the correct device and click **Настроить**. The setup utility asks the running PAPPL service for available physical devices, filters `usb://` devices whose IEEE-1284/device information identifies an M1132, and lets you select the device if more than one is found.

The resulting PAPPL physical queue uses the actual `usb://...` URI. USB port-status polling and the original foo2zjs PJL status requests remain enabled.

### RAW 9100

Enter the router/print-server hostname or IP. The physical queue uses `m1132raw://HOST:9100` and remains strictly one-way.

In both cases macOS gets the same visible queue:

**HP LaserJet M1132 Native** -> `ipp://localhost:8132/ipp/print/HP_M1132`

Switching modes simply recreates the PAPPL physical queue while keeping the same driverless macOS-facing queue name.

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

## Alpha 5 audit fixes

- PAPPL updated from 1.4.11 to **1.4.12** (USB/error-handling and locking bug-fix release).
- A4 is now a complete in-driver `media_default` with dimensions, margins, source and type, so PAPPL queue creation no longer depends on later `-o media=...` options.
- PAPPL state is forced to `/Library/Application Support/HP-M1132-Printer-App/` through `XDG_CONFIG_HOME`, so the physical queue survives launchd restarts/reboots deterministically.
- the encoder child closes inherited file descriptors before `exec`, preventing leaked USB/TCP/listener handles.
- RAW connect now rejects poll HUP/ERR/NVAL explicitly.
- Mach-O bundling now fails closed on unresolved non-system dylib dependencies.
- static PAPPL linking now uses `pkg-config --static --libs pappl`, so `Requires.private`/`Libs.private` dependencies are not silently omitted.
- helper path construction is bounds-checked and cannot silently truncate a long path.
- the unused alpha2 runtime `ipptransform` binary was removed instead of pretending PAPPL 1.4.x was wired for direct PDF input.
- OpenSSL is now pinned and statically linked, and libcups D-Bus support is disabled, removing accidental Homebrew dylib dependencies that required macOS 26.
- the native macOS builder is forced to arm64-only for libcups/PAPPL instead of producing a broken mixed universal build against arm64-only dependencies.
- The current SwiftUI app uses a local IPP query to check printer state regardless of system language.
- package staging strips AppleDouble `._*` metadata before `pkgbuild`.

## Alpha limitations

The builder targets Apple Silicon and macOS 13 or later. Executables are ad-hoc signed. The installer is unsigned and not notarized. Physical USB, RAW and Windows printer tests are still required. Mixed page sizes within one job are unsupported. The release/ directory contains historical alpha5 artifacts. Get current installers from GitHub Releases.
