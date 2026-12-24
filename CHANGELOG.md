# Changelog

## 0.17.0-alpha17

- Translated the application UI, user-visible service and setup messages, test page, and project documentation into English.

## 0.16.0-alpha16

- Scanner validates USB packet sizes, image bounds, line lengths, and image presence. Malformed device responses fail the job.
- Stale service responses no longer overwrite scanner state after a mode change. Diagnostics and removal resolve the installed app path.
- Test pages are tracked in the original queue. Fixed raster short-read handling and resource cleanup after build failures.
- Fixed folder selection in the ImageCaptureCore test. Confirmed grayscale scanning on a physical M1132 at 300 DPI, 2480×3508 pixels.

## 0.15.0-alpha15

- Added native M1132 USB scanning through eSCL/AirScan. The ARM64-only service and watcher use a separate user LaunchAgent and do not depend on the HP Scanner module or Rosetta.
- Added scanner enable/disable, status, restart, Image Capture launch, and service log controls to the USB tab. Scanner lifecycle is managed independently from print queues.
- ImageCaptureCore discovered the test service; a physical MFP completed a color A4 scan at 150 DPI. A subsequent print test job completed in CUPS.
- Bundled scanner sources and required licenses. An existing HP Scanner module may appear as a second entry; it is not automatically disabled.

## Earlier functionality

- Separate USB, RAW, and Windows queues; duplicate connection checks; preserve profiles for other printers.
- Connection list, default selection, removal of an individual queue or driver, and M1132 icon.
- USB auto-detection, connection checks, service recovery after sleep, and adaptive Windows setup layout.
- Test page printing and job status checks against the selected printer.
