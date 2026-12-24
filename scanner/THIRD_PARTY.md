# Scanner prototype provenance and licenses

- `m1132-escl.swift` is based on `scanner/m1132-escl.swift` from
  [tema-mazy/apple-silicon-hp-mf1132](https://github.com/tema-mazy/apple-silicon-hp-mf1132),
  licensed GPL-2.0-or-later. The upstream source and license notices are kept in
  this directory; local modifications are identified in the source header.
- `PROTOCOL.md` is from
  [F1f0mp4/m1132-scan](https://github.com/F1f0mp4/m1132-scan), Copyright (c) 2026
  Filip Tarcala, MIT. `LICENSE-MIT-m1132-scan` contains its license. The MIT
  protocol document is included for reference; no code from `m1132scan.swift`
  is included.
- [dmbus/hp-m1132-macos-driver](https://github.com/dmbus/hp-m1132-macos-driver)
  uses the same upstream eSCL source, so it was not treated as an independent
  implementation.
- [grk/brother-escl](https://github.com/grk/brother-escl) was reviewed as an
  ImageCaptureCore/eSCL compatibility reference. No Brother source files are
  copied into this prototype.

The scanner executable is a separate process from the printer application.
The release bundle includes this source directory in the complete source
archive, this provenance document, and the GPL-2.0-or-later license text.
