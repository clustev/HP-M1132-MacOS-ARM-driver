# HP M1132 Driver for macOS

HP M1132 Driver provides monochrome printing and flatbed scanning for the **HP LaserJet Professional M1132 MFP** on Macs with Apple silicon. The application, print service, and scanner service run natively on ARM64 without Rosetta or proprietary HP driver software.

[Download the disk image](https://github.com/clustev/HP-M1132-MacOS-ARM-driver/releases/download/v0.16.0-alpha16/HP-M1132-Driver-0.16.0-alpha16.dmg) · [Release notes and checksums](https://github.com/clustev/HP-M1132-MacOS-ARM-driver/releases/tag/v0.16.0-alpha16) · [Source archive](https://github.com/clustev/HP-M1132-MacOS-ARM-driver/releases/download/v0.16.0-alpha16/HP-M1132-Driver-Source-0.16.0-alpha16.tar.gz)

| Requirement | Details |
| --- | --- |
| Supported device | HP LaserJet Professional M1132 MFP |
| Hardware | Mac with Apple silicon |
| Deployment target | macOS 13 Ventura or later |
| Current release | 0.16.0-alpha16 · Prerelease |
| Application interface | Russian |
| Distribution | Disk image containing a self-contained, ad hoc signed application |

## Connection options

| Connection | Printing | Scanning | Configuration |
| --- | --- | --- | --- |
| Direct USB | Yes | Yes | Connect the MFP to the Mac and select it from the detected devices. |
| RAW TCP | Yes | No | Enter the print server hostname or IP address and TCP port. The default port is 9100. |
| Windows SMB | Yes | No | Enter the Windows computer name or IP address, printer share name, and sign-in details. |

Scanning requires a direct USB connection to the Mac. The local AirScan service makes the USB scanner available to applications on that Mac only.

### USB

The application detects connected devices and checks the USB printer interface for status information. The print service reads printer status responses after each USB job. The scanner uses a dedicated USB interface and can be enabled independently of the print queue.

### RAW TCP

The print server must accept a ZjStream print job over a raw TCP connection. Ports 1–65535 are supported. Enclose IPv6 addresses in square brackets, for example `[fd00::1]`.

The network encoder omits printer status requests. The connection is one-way. Successful transmission confirms that the print data was sent to the server. Physical completion must be verified at the printer.

### Windows SMB

For a shared printer at `\\OFFICE-PC\HP1132`, enter `OFFICE-PC` as the server and `HP1132` as the share name. The Windows queue must accept preformatted RAW print jobs.

The application supports authenticated access and guest access where permitted by the server. It stores Windows credentials in the current user's macOS Keychain. Setup checks TCP port 445. Authentication and print permissions are evaluated when a job is submitted.

## Printing capabilities

The application creates standard macOS print queues through IPP Everywhere. Users can select a configured queue in the system print dialog.

| Feature | Supported settings |
| --- | --- |
| Output | Single-sided monochrome printing at 1200 × 600 dpi |
| Print quality | Normal (default) and Draft |
| Print density | Five encoder levels derived from printer and job darkness settings |
| Image processing | Grayscale conversion to a 1-bit raster using blue-noise dithering |
| Paper sizes | A4 (default), A5, A6, ISO B5, Letter, Legal, Executive |
| Envelope sizes | DL, C5, No. 10, Monarch |
| Media sources | Automatic, main tray, manual feed, envelope |
| Media types | Plain paper, letterhead, cardstock, labels, envelopes, transparencies, recycled paper |
| Page layout | Automatic scaling by default, with 4 mm margins on each edge |
| Multi-page jobs | Multiple pages of the same dimensions encoded as a single ZjStream document |

The settings available in the print dialog depend on the application and macOS version. Media source settings describe how the driver encodes a job. Physical feed options depend on the device.

### Queue management

- Create separate queues for USB, RAW TCP, and Windows connections, including multiple destinations of the same type.
- Select an existing queue, edit its connection settings, or add another printer.
- Detect duplicate connections and update an existing queue after confirmation.
- Set the default printer for the current user or remove an individual queue.
- Check the selected connection and queue status. The application also checks service availability after the Mac wakes while the application is open.
- Submit a single A4 test page directly to the local print service and track the job in the selected queue.
- Review connection errors, service status, and recent log entries in the diagnostics window.

The configuration utility checks for active jobs before replacing a queue and retains a recovery snapshot during reconfiguration. Network setup can proceed while a destination is offline if the user confirms that choice.

## Scanning capabilities

The scanner service communicates with the MFP through Apple's IOUSBHost framework. It publishes a local eSCL (AirScan) device through Bonjour for macOS ImageCaptureCore clients.

| Feature | Supported settings |
| --- | --- |
| Scanner name | HP LaserJet M1132 MFP USB |
| Input | Flatbed, one scan region per request |
| Resolution | 150, 300, or 600 dpi |
| Color modes | 24-bit RGB, 8-bit grayscale, thresholded black and white |
| Output formats | JPEG, PNG, single-page PDF |
| Service controls | Enable, disable, monitor status, restart, and open Image Capture |
| Job management | One active scan at a time, cancellation, and automatic expiration of uncollected results |

The scanning application determines which settings and file formats are available. The service holds the encoded document in memory until it is retrieved or expires. Uncollected results expire after five minutes.

The current implementation reads up to 11.22 inches of the document height. For a full A4 request, it fills approximately 12 mm at the bottom of the output image with white. Place essential content within the readable area.

## Installation and configuration

1. Download the disk image and open it in Finder.
2. Drag **HP M1132 Driver.app** to **Applications** or `~/Applications`. Eject the disk image before opening the installed copy.
3. Launch the application. Allow background operation and local network access when prompted for the selected features.
4. Select **USB**, **RAW TCP**, or **Windows**. Enter the connection details listed above and select **Add**.
5. Select **Test Page** to submit one A4 sheet. For subsequent jobs, select the new printer in the macOS print dialog.

The application interface is in Russian. This document uses English translations of the controls. The application is ad hoc signed and has not been notarized by Apple. macOS may require confirmation on first launch.

### Enable USB scanning

1. Connect the MFP directly to the Mac and open the **USB** tab.
2. Enable scanning and wait for the scanner status to indicate that the device is ready.
3. Open **Image Capture** from the application and select **HP LaserJet M1132 MFP USB**.
4. Select the scan area, resolution, color mode, and destination, then start the scan.

If a legacy HP scanner module is installed, macOS may display a second scanner entry. The application detects the legacy M1130/M1210 module and leaves it installed. Select the device name shown above to use the native service.

### Update an existing installation

Wait for active jobs to finish and quit the application. Replace the installed copy in the same folder, reopen it, select each existing queue, and choose **Configure**. Updating a legacy queue named **Native** changes its display name while preserving its internal identifier.

Migration from a system-wide print service may require administrator authorization. Windows credentials may need to be entered again after an upgrade.

### Remove a queue or uninstall the application

- To remove one printer, select its queue and choose **Remove Printer** from the **…** menu.
- To disable scanning, turn off scanning on the **USB** tab.
- To remove the installation, open the settings menu and choose **Uninstall Driver**. Confirm removal of the managed queues, background services, settings, and Windows profiles. The application then attempts to move itself to the Trash.

## Diagnostics and troubleshooting

Open the diagnostics window using the waveform icon. The report includes queue status, service registration details, and recent print and scanner logs. Review document names, network addresses, and user names before sharing a report.

| Symptom | Recommended action |
| --- | --- |
| USB device is missing | Check the power and cable, open the USB tab, and repeat device discovery. |
| RAW TCP or Windows server is unavailable | Verify the address, port, and macOS local network permission. For Windows, verify the share name and account permissions. |
| A job was accepted but no page was printed | Check the macOS queue, the destination server, and the printer before resubmitting the job. |
| Background printing is unavailable | Select **Print in Application** if offered. Keep the application open until all jobs have finished. |
| Scanner is missing or unresponsive | Check the USB connection and scanner status. Use **Restart Scanner** in the diagnostics window. |

## Service architecture

The print service uses PAPPL and listens on `localhost:8132`. macOS converts application output to PWG Raster. The driver prepares a monochrome raster and selects the USB or network version of foo2zjs to generate ZjStream data. Windows printing uses the macOS CUPS SMB backend.

The scanner service listens on `127.0.0.1:18132` and uses local-only Bonjour registration. A USB watcher starts the service when the scanner interface appears and stops it when the device disconnects.

Both services run as per-user LaunchAgents. They can remain active after the application window closes and stop at logout. CUPS queues are shared at the system level. Use one active driver session per Mac to avoid conflicting service registrations and port assignments.

| Resource | Location |
| --- | --- |
| Print agent | `~/Library/LaunchAgents/com.alessia.hp-m1132.agent.plist` |
| Scanner agent | `~/Library/LaunchAgents/com.alessia.hp-m1132.scanner.plist` |
| State and logs | `~/Library/Application Support/HP M1132 Driver/` |
| Log files | `driver.log`, `agent.log`, `scanner.log` |

## Verification and known limitations

Physical testing on Apple silicon with macOS 27.3 confirmed RGB scanning at 150 dpi and grayscale scanning at 300 dpi through ImageCaptureCore. Direct eSCL testing also confirmed black-and-white scanning at 600 dpi. The [release audit](RELEASE_AUDIT.md) identifies the checks performed specifically for alpha16.

Compatibility with macOS 28 has not been verified. Separate testing of the Image Capture and Preview interfaces, concurrent printing and scanning, and USB disconnection during an active scan remains outstanding. The driver does not report toner levels or provide automatic duplex printing.

## Building from source

Build on a Mac with Apple silicon, Xcode Command Line Tools, and Homebrew. Run the following commands from the repository root as the current user.

```bash
bash scripts/static-audit.sh
bash tests/test_scanner_airscan.sh
bash scripts/build-macos.sh
```

The build produces the application bundle and disk image in `dist/`. The scanner test uses a simulated device and a local AirScan service. GitHub Actions also mounts the disk image, copies the application, verifies its signature, and exercises the copied installation.

To verify a release, download the disk image, source archive, and `SHA256SUMS.txt` into the same directory. Run the following command from that directory.

```bash
shasum -a 256 -c SHA256SUMS.txt
```

## Documentation and licensing

The project-specific source code is licensed under the [GNU General Public License, version 2 or later](LICENSE). Third-party components retain their respective licenses.

- [Release history](CHANGELOG.md)
- [Release audit](RELEASE_AUDIT.md)
- [Scanner implementation and hardware tests](scanner/README.md)
- [USB scanner protocol](scanner/PROTOCOL.md)
- [Printing components and licenses](THIRD_PARTY.md)
- [Scanner components and licenses](scanner/THIRD_PARTY.md)
