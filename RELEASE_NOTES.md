# HP M1132 Driver 0.17.0-alpha17

Pre-release of the native Apple Silicon driver for HP LaserJet M1132 printing over USB, RAW TCP, or Windows SMB, with native USB scanning.

## Changes

- Translated the application interface, setup and service errors, test page, and project documentation into English.
- Scanner validates USB packet sizes, image bounds, line lengths, and image presence; malformed device responses fail the scan job.
- Stale service responses no longer overwrite scanner state after a mode change. Diagnostics and removal resolve the installed application path.
- Test pages are tracked in the selected queue. Raster short reads and resource cleanup on build errors are handled.

## Installation

1. Download `HP-M1132-Driver-0.17.0-alpha17.dmg` and move the app to Applications.
2. For an existing installation, quit the previous version, replace it, and select Configure for the existing queue.
3. Enable scanning on the USB tab. In Image Capture, select **HP LaserJet M1132 MFP USB**.

## Limitations

The app is locally signed and not notarized by Apple. A legacy HP scanner module may appear as a separate entry. The bottom 12 mm of A4 scans are padded white. Compatibility with macOS 28 has not been confirmed.

The Source archive contains this release's source. `SHA256SUMS.txt` can be used to verify the DMG and source archive.
