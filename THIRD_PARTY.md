# Third-party components

- **PAPPL 1.4.12** — Apache-2.0 with the project's documented CUPS linking exception.
- **libcups 3.0.2** — Apache-2.0 WITH LLVM-exception.
- **OpenSSL 3.x** — Apache-2.0; build dependency of libcups TLS code. The service itself is configured `no-tls` and bound to localhost, but libcups 3 requires TLS support at build time.
- **libusb 1.0.30** — LGPL-2.1-or-later, used by PAPPL for direct USB printer access.
- **foo2zjs snapshot 6e6f083b235b** — GPL-2.0-or-later; includes JBIG code used by foo2zjs.

The build script verifies SHA-256 for downloaded source archives and packages the relevant source/license material.

## Local PAPPL USB read patch

The packaged build applies one narrow source patch to PAPPL 1.4.12 `device-usb.c`: the bulk-IN read timeout is reduced from 10000ms to 150ms and `LIBUSB_ERROR_TIMEOUT` is returned to the driver as a normal 0-byte read. This exists solely so the USB mode can keep the M1132's original PJL `INFO STATUS` / `USTATUS` requests **and consume their replies** without introducing a 10-second no-data stall. Real libusb errors still propagate as errors. RAW mode never calls the USB read path.

## Two foo2zjs variants

The package contains two binaries built from the same pinned foo2zjs source snapshot.

### `foo2zjs-usb`

This is built from the **pristine** source. The HP Pro status/backchannel PJL commands remain present:

- `@PJL INFO STATUS`
- `@PJL USTATUS DEVICE = ON`
- `@PJL USTATUS JOB = ON`
- `@PJL USTATUS PAGE = ON`
- `@PJL USTATUS TIMED = 30`

This variant is used only when the physical PAPPL device URI begins with `usb://`.

### `foo2zjs-network`

This is built from a second copy of the same pinned source with only the five status/backchannel lines above removed. Print-setting PJL commands such as density, economode and RET remain intact.

This variant is used for `m1132raw://` print-server queues so a simple router does not need to carry printer backchannel traffic.

The build fails if the network binary still contains those requests or if the USB binary unexpectedly loses them. The generated package includes the exact network-patched source tree, the pristine USB source tree, and the original upstream source archive.

## Monochrome IPP compatibility

The application patches PAPPL printer-ipp.c during the build. scripts/patch-color.py maps standard job color modes to the single supported monochrome output before validation.

PAPPL's optional macOS menu bar thread is disabled in this build. The per-user agent runs headlessly and SwiftUI provides status.
