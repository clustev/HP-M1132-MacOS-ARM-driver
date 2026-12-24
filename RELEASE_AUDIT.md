# Alpha11 release checks

The build uses macOS 15 arm64. See the GitHub Actions run for each commit for actual results.

- SwiftUI mode changes and field editing, invalid SMB configuration and custom TCP port bounds.
- Transport, cancellation, rollback, profile and CUPS failure tests. Static analysis and ASan/UBSan for portable modules.
- Verify app signing and mount the DMG. Exercise the copied app after ejecting the volume.
- Exercise a disabled LaunchAgent and foreground setup, resume, printing, reconfiguration and shutdown.
- Configure a local agent, check strict IPP validation with standard and invalid modes, capture the test page and a default RGB PDF on an ephemeral loopback port and reconfigure.

The macOS runner checks a zero-payload TCP preflight, one test document with a two-copy queue default, and the final encoded page/copy records. Loopback does not trigger a Local Network privacy alert.

Manual checks still required on the target Mac include first launch and permission prompts, a real upgrade, PDF printing from a graphical application, USB and Windows SMB. A RAW write cannot confirm physical delivery.
