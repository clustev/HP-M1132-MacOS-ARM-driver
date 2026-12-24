# Alpha 8 verification

Exercise the SwiftUI form before packaging and again in the expanded installer. Check the system CUPS query with a Russian locale on the macOS runner. Simulated tests cover first RAW setup, unavailable CUPS, a transient failure and a conflicting queue. Physical printing is separate.

# Alpha 7 verification

The macOS workflow exercises the packaged AppKit field editor and all three mode selectors. This does not measure a specific Mac, its input method or a physical printer.

# Alpha 6 verification

Use the macOS workflow for native compilation, package checks and the prerelease. The portable tests exercise the backend contract and transactional setup with substitutes for Apple services. A physical Windows share, system keychain access from launchd, USB delivery and RAW hardware require on-device validation.

## Historical alpha5 release audit

Status: **native arm64 macOS release build passed.**

Validated on Apple Silicon macOS 26.6.2:

- unit tests for option mapping, RAW URI parsing and complete writes;
- PAPPL 1.4 callback/API contract syntax check;
- AddressSanitizer + UndefinedBehaviorSanitizer module tests;
- Clang static analyzer and strict syntax checks;
- shell/plist syntax validation;
- one-way RAW transport isolation and USB-only bounded backchannel/status checks;
- transactional transport reconfiguration and deterministic PAPPL state paths;
- pinned dependency SHA checks for libcups 3.0.2, PAPPL 1.4.12, libusb 1.0.30, OpenSSL 3.6.4 and foo2zjs;
- arm64-only native dependency/app build;
- OpenSSL static linking and libcups D-Bus disablement;
- zero Homebrew/build-tree dylib references in the final executable;
- `osacompile` success for HP M1132 Setup.app;
- strict ad-hoc codesign verification for the main executable and Setup.app;
- AppleDouble-free package payload;
- `pkgbuild` success.

Final package:

`HP-M1132-Printer-Application-0.5.0-alpha5.pkg`

SHA-256:

`ff1dae1e3adc28a5b49e09b896a77233b1c3ea9735fd0acd174d83dcaf22e4a8`

The main executable and both foo2zjs encoders are Mach-O arm64. The main executable declares macOS 13.0 as its minimum OS and only references system libraries/frameworks.

Physical printing through the target HP LaserJet Professional M1132 MFP is not part of the automated package build and remains the final hardware validation step. The package is not Developer ID signed/notarized.
