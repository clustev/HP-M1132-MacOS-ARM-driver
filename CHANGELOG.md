# История изменений

## 0.16.0-alpha16

- Сканер проверяет размер USB-пакетов, границы области, длину строки и наличие изображения. Некорректный ответ устройства завершает задание с ошибкой.
- Устаревший ответ службы больше не перезаписывает состояние после переключения сканера. Диагностика и удаление учитывают путь установки приложения.
- Пробная страница отслеживается в исходной очереди. Исправлены обработка неполного чтения растра и освобождение ресурсов при ошибках сборки.
- Исправлен выбор папки в тесте ImageCaptureCore. На физическом M1132 подтверждён скан в оттенках серого при 300 DPI, 2480×3508 пикселей.

## 0.15.0-alpha15

- Добавлено нативное USB-сканирование M1132 через eSCL/AirScan. Служба и watcher собираются только для ARM64, запускаются отдельным пользовательским LaunchAgent и не используют HP Scanner module или Rosetta.
- В USB-вкладке приложения добавлены включение/выключение сканера, состояние, перезапуск, открытие «Захвата изображений» и журнал службы. Установка и удаление управляют scanner LaunchAgent отдельно от очередей печати.
- ImageCaptureCore обнаружил тестовую службу; на физическом МФУ выполнено цветное сканирование A4 при 150 DPI. После него тестовое задание печати завершилось в CUPS.
- Пакет включает исходники сканера и необходимые лицензии. Старый HP Scanner module, если он установлен, может показываться рядом с AirScan как вторая запись; системный компонент не отключается автоматически.

## 0.14.0-alpha14

- Отдельные USB, RAW и Windows очереди, проверка повторного добавления и сохранение профилей соседних принтеров.
- Список подключений, выбор по умолчанию, удаление одной очереди или драйвера, значок M1132.
- Автопоиск USB, проверка выбранного подключения и службы после сна, адаптивное окно Windows.
- Пробная страница и запрос состояния задания по адресу выбранного принтера.

## 0.13.0-alpha13

- Scale the A4 test sheet separately for 1200 horizontal and 600 vertical dpi. Supersedes alpha12, whose diagnostic image was too small.
- Check all five text samples and eleven gray swatches before packaging and compare encoded image records on the wire with the original bitmap.

## 0.12.0-alpha12

- During RAW and Windows setup, the active print service also connects to the selected host without sending print data. Wait for access before committing the new configuration.
- Submit one bundled A4 PWG raster to local PAPPL with a single Print-Job request. Show feedback for its job ID. Leave regular CUPS jobs unchanged.
- Verify zero-byte service probes in both launch modes and one completed test job after a failed first TCP connection.

## 0.11.0-alpha11

- Perform a native Network.framework TCP preflight during RAW and SMB setup. Keep it alive while macOS asks for Local Network permission. Associate the user agent with the app.
- Ship a single A4 test PDF and request one copy, page one and no banners. Check outstanding jobs and debounce test submissions. Log encoded page counts.
- Exercise the actual Swift preflight and test-print code in CI. Check the transmitted ZjStream page and copy counts with a two-copy user default.

## 0.10.0-alpha10

- Retry failed per-user registration and reconcile an already-loaded agent. Check the legacy service even with a stale plist. Generate fresh user-owned settings on retry.
- Offer an explicit foreground print session when LaunchAgent registration fails. Its lifetime follows the open app. Restore saved printer state on the next launch.
- Preserve launchctl diagnostics without suggesting root. Skip lpstat for a missing queue.
- Exercise declined registration, first setup, resume, reconfiguration, PDF printing and orderly shutdown in the macOS integration test.

## 0.9.0-alpha9

- Accept known monochrome, auto, bi-level and color requests on the monochrome IPP endpoint. Preserve strict validation of unsupported keywords.
- Support explicit TCP ports, default 9100. Add test printing and log diagnostics to the compact SwiftUI window.
- Ship a drag-install DMG. Run the engine in a user LaunchAgent and use the user keychain. Keep privileged operations limited to disabling the prior system service and a fallback for CUPS queue creation.
- Verify a mounted, copied app and a loopback RAW print on macOS.

## 0.8.0-alpha8

- SwiftUI setup and secure password entry for macOS 13 and later. Preserve USB, RAW 9100, Windows SMB and asynchronous probes.
- Read printer state, device URI and queue presence through system CUPS IPP instead of matching English lpstat messages. Retry one transient connection failure.
- Identify the setup step and allow copying the error details. Added localized first-install and unavailable CUPS regression tests.

## 0.7.0-alpha7

- Replaced AppleScript setup dialogs and the Windows password prompt with native AppKit controls. Switching modes retains entered fields.
- Run address validation, network checks, USB discovery and authorization outside the main thread. Discard stale probe results.
- Verify typing and switching using the packaged app on the macOS runner.

## 0.6.0-alpha6

- Rebuilt from alpha5 main. Added Windows SMB with optional credentials in the System keychain, guest mode, timeout, cancellation and profile cleanup.
- Renamed the installer and Setup app to HP M1132 Driver and restored the printer icon.
- Propagate final device write failures in our private PAPPL build. Reject empty files, malformed RAW addresses and repeated writes to failed encoders.
- Keep rollback state through CUPS verification, preserve existing front-end settings, check pause/disable, serialize setup and retain migration originals.
- Validate shell scripts individually, restrict the embedded source archive, improve state diagnostics and verify Mach-O dependency rewrites.

## 0.5.0-alpha5

- Fixed PAPPL `media_ready` initialization for every advertised media source.
- Corrected darkness semantics: neutral configured darkness is 50 and per-job offset is clamped before mapping to foo2zjs density.
- Replaced unsupported PAPPL device-URI hot-swap with a transactional queue reconfiguration helper and state rollback.
- Added interrupted-transaction recovery and idle-job guards before transport changes.
- Added CUPS ingress gating during transport changes and guaranteed re-enable on success/failure.
- Made the foo2zjs stdin pipe non-blocking with poll-based stall timeout and cancellation checks.
- Kept the PAPPL web UI local-only, removed web-log exposure, and added launchd `Umask=0077`.
- Unified package/application version propagation from the VERSION file.
- Forced native dependency builds to arm64 and fixed the Setup AppleScript so the release passes real `osacompile` on macOS.
- Pinned OpenSSL 3.6.4 and linked it statically; disabled libcups D-Bus to eliminate Homebrew runtime dylibs and preserve the macOS 13 deployment target.
- Removed AppleDouble `._*` metadata from the staged package payload.


## 0.4.0-alpha4

- Replaced the legacy PPD/filter architecture with a PAPPL Printer Application front end.
- Added separate physical transports for direct USB and strict one-way RAW 9100 print servers.
- Split foo2zjs into USB and network encoders; network build removes PJL status/backchannel requests only.
- Added USB GET_PORT_STATUS and bounded PJL backchannel draining.
- Updated PAPPL to 1.4.12 and pinned libcups 3.0.2 and libusb 1.0.30.
- Added deterministic launchd state/config/spool paths.
- Added complete A4 media defaults so PAPPL validates printer creation correctly.
- Fixed inherited child file descriptors, RAW poll error handling, diagnostics environment propagation, and USB device-list parsing.
- Made Mach-O dependency bundling fail closed.
- Fixed static PAPPL linking to use `pkg-config --static --libs pappl` so private dependencies are included.
- Added checked helper-path construction instead of silent `snprintf` truncation.
- Added ASan/UBSan, GCC analyzer, Clang strict syntax, API-contract, shell, transport-isolation and build-script gates.
