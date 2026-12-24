# HP M1132 Driver 1.0.0

First stable release of the native Apple Silicon driver for HP LaserJet M1132 printing over USB, RAW TCP, or Windows SMB, with native USB scanning.

## Features

- Separate print queues for USB, RAW TCP, and Windows SMB connections.
- Queue status, connection configuration, default printer selection, removal, diagnostics, and test-page printing.
- Native ARM64 USB scanner service exposed through eSCL/AirScan to Image Capture and compatible macOS scan clients.
- Application interface, setup, service errors, test page, and documentation in English.

## Installation

1. Download `HP-M1132-Driver-1.0.0.dmg` and move the app to Applications.
2. For an existing installation, quit the previous version, replace it, and select Configure for the existing queue.
3. Enable scanning on the USB tab. In Image Capture, select **HP LaserJet M1132 MFP USB**.

## Verification and limitations

GitHub Actions built and verified the ARM64 disk image, exercised the application, and passed the scanner service checks. Physical-device checks confirmed RGB scanning at 150 DPI and grayscale scanning at 300 DPI through ImageCaptureCore; direct eSCL checks confirmed black-and-white scanning at 600 DPI. RAW TCP printing was also confirmed by the project maintainer.

The app is locally signed and not notarized by Apple. A legacy HP scanner module may appear as a separate entry. The bottom 12 mm of A4 scans are padded white. Compatibility with macOS 28 has not been confirmed. Cancellation, concurrent print and scan, USB disconnect during a job, and sleep/wake have not been verified.

The Source archive contains this release's source. `SHA256SUMS.txt` can be used to verify the DMG and source archive.
