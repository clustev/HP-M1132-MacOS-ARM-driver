# Native M1132 USB Scanning

Native USB scanning is included starting with `0.15.0-alpha15` and is managed from the app's USB tab. Setup installs a per-user LaunchAgent only when scanning is enabled. Print queues and their services remain independent.

The Swift service is built for ARM64 and directly accesses the scanner USB interface through Apple's `IOUSBHost`. It does not call the HP Scanner module and does not require Rosetta. eSCL is published through Bonjour for the local Mac only; the HTTP listener is bound to `127.0.0.1`.

## Automated checks

- ARM64 build targeting macOS 13.
- Local-only Bonjour publication of `_uscan._tcp`.
- ImageCaptureCore discovery and opening of the eSCL scanner.
- Synthetic page transfer through ImageCaptureCore.
- HTTP/eSCL, XML, PNG/PDF formats, and rejection of unsupported 1200 DPI.
- A4 at 150 DPI produces 1240×1754 pixels. The bottom is padded white because the M1132 glass ends at 11.22 inches while A4 is 11.69 inches long.

Run the automated suite with the repository's scanner test target.

## Physical device checks

On Apple Silicon with macOS 27.3, the service started with the new USB watcher and appeared in ImageCaptureCore as a Bonjour/TCPIP device. A real color A4 scan at 150 DPI produced a 1240×1754 JPEG. Direct eSCL jobs on the same MFP checked Grayscale8 at 300 DPI (2550×3508) and BlackAndWhite1 at 600 DPI (5100×7016). Temporary files were removed after size checks.

After scanning, a one-page PDF was submitted through `HP_M1132_Native`. CUPS job `HP_M1132_Native-55` completed and the queue remained ready. Physical paper output was not observed separately. Concurrent print and scan, cancellation, USB disconnect, and sleep/wake have not been checked.

The service is a separate ARM64 Mach-O with no Intel slice. The legacy `HP M1130_M1210 Scanner` installed on the test Mac contains x86_64/i386 slices; the new service does not use or remove it.

On the test Mac, ImageCaptureCore lists the legacy HP USB entry and AirScan entry at the same time. A matching UUID does not cause ImageCaptureCore to merge them. Removing the duplicate currently requires disabling or removing the legacy HP scanner module, which the driver does not do automatically.

The standard Image Capture and Preview windows have not been manually checked. Discovery, sessions, and physical scanning were verified through ImageCaptureCore, the API also used by Apple apps. macOS 28 has not been tested; the native ARM64 build removes the Rosetta dependency, but future macOS compatibility still needs validation.

## Known limitations

Build, LaunchAgent management, service status, restart, diagnostics, and removal integration are implemented in the app. The UI was compile-checked and exercised in CI. ImageCaptureCore was physically checked in RGB at 150 DPI and grayscale at 300 DPI (2480×3508) on alpha16. Cancellation, scan-time errors, concurrent print and scan, USB disconnect during a job, and sleep/wake remain unverified.

The service does not write documents to its log. A temporary result is held in memory until delivered to the client and is removed from job state after delivery or retention expiry.

## Sources and licenses

Code provenance and license texts are listed in [THIRD_PARTY.md](THIRD_PARTY.md). The package includes the corresponding license texts, provenance document, and scanner source archive.
