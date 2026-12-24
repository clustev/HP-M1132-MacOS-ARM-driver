# Audit 1.0.0

| Area | Method and result |
| --- | --- |
| C printing, CUPS, Bonjour, raster generation | Clang Analyzer completed without warnings after fixes. Parameter, RAW URI, and output modules were checked with ASan and UBSan. |
| Printing and setup | USB, RAW, SMB, cancellation, and rollback checks passed, including 31 setup scenarios. Test page geometry and 11 grayscale levels were checked. Maintainer confirmed RAW TCP printing on the physical MFP. |
| SwiftUI and background services | ARM64 interface build and shell/service setup scenarios checked. GitHub Actions launched the interface and checked the app copied from the DMG. |
| AirScan | Bonjour, XML, PNG, PDF, JPEG, rejection of 1200 DPI, and prevention of repeated page retrieval checked in simulation. |
| Physical MFP | macOS 27.3 on Apple Silicon. ImageCaptureCore produced a color JPEG at 150 DPI and grayscale JPEG at 300 DPI. Direct eSCL checked black-and-white at 600 DPI. Temporary scan files were removed. |

## Verification limits

Paper output was not observed separately during the documented physical-device audit. A real Windows server, the Image Capture and Preview interfaces, concurrent printing and scanning, cable removal during a job, and sleep/wake were not separately verified. macOS 28 has not been tested. Static analysis and automated checks do not rule out issues in untested scenarios.
