# Changelog

## 1.0.0

First stable release of the native Apple Silicon HP M1132 driver.

- Native monochrome printing through separate USB, RAW TCP, and Windows SMB queues.
- Queue selection, connection updates, duplicate detection, default-printer selection, removal, status reporting, and test-page submission.
- Native USB scanning through eSCL/AirScan and ImageCaptureCore, with service controls in the application.
- English application interface, setup messages, diagnostics, and documentation.
- Scanner validates USB packet sizes, image bounds, line lengths, and image presence. Malformed device responses fail the scan job.
- Stale service responses no longer overwrite scanner state after a mode change. Diagnostics and removal resolve the installed app path.
- Test pages are tracked in the selected queue. Raster short reads and resource cleanup on build errors are handled.
