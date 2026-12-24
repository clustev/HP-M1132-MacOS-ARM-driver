// Lists scanners exposed to the same ImageCaptureCore browser used by
// Preview and Image Capture.
import Foundation
import ImageCaptureCore

final class ScannerBrowser: NSObject, ICDeviceBrowserDelegate, ICScannerDeviceDelegate {
    let scanRequested: Bool
    let outputDirectory: URL
    let expectedName: String
    var found = false
    var sessionOpened = false
    var sessionFinished = false
    var scanFinished = false
    var scanSucceeded = false
    init(scanRequested: Bool, outputDirectory: URL, expectedName: String) {
        self.scanRequested = scanRequested
        self.outputDirectory = outputDirectory
        self.expectedName = expectedName
    }
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        let name = device.name ?? "?"
        print("DEVICE: \(name) type=\(device.type.rawValue) transport=\(device.transportType ?? "?") moreComing=\(moreComing)")
        guard device.type.rawValue & ICDeviceTypeMask.scanner.rawValue != 0,
              name.contains(expectedName), let scanner = device as? ICScannerDevice else { return }
        found = true
        scanner.delegate = self
        scanner.requestOpenSession()
    }
    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        print("REMOVED: \(device.name ?? "?") moreGoing=\(moreGoing)")
    }
    func didRemove(_ device: ICDevice) {}
    func device(_ device: ICDevice, didOpenSessionWithError error: (any Error)?) {
        print("SESSION: \(error.map { String(describing: $0) } ?? "opened")")
        sessionFinished = true
        if error == nil { sessionOpened = true }
    }
    func device(_ device: ICDevice, didCloseSessionWithError error: (any Error)?) {}
    func scannerDevice(_ scanner: ICScannerDevice, didSelect functionalUnit: ICScannerFunctionalUnit, error: (any Error)?) {
        let resolutions = functionalUnit.supportedResolutions.map(String.init).joined(separator: ",")
        print("UNIT: \(functionalUnit.type.rawValue) resolutions=\(resolutions) size=\(functionalUnit.physicalSize) error=\(error.map { String(describing: $0) } ?? "none")")
        guard scanRequested, error == nil else { return }
        functionalUnit.resolution = 150
        functionalUnit.pixelDataType = .RGB
        functionalUnit.bitDepth = .depth8Bits
        // ImageCaptureCore's physicalSize units differ across macOS releases.
        // Use the physical-width ratio to select A4 instead of assuming inches
        // or centimetres; the advertised full height is the A4 height.
        let a4Width = functionalUnit.physicalSize.width * 210.0 / 215.9
        functionalUnit.scanArea = NSRect(origin: .zero,
                                          size: NSSize(width: a4Width, height: functionalUnit.physicalSize.height))
        scanner.transferMode = .fileBased
        scanner.downloadsDirectory = outputDirectory
        scanner.documentName = "m1132-airscan-probe"
        scanner.documentUTI = "public.jpeg"
        scanner.requestScan()
    }
    func scannerDevice(_ scanner: ICScannerDevice, didScanTo url: URL) {
        print("SAVED: \(url.path)")
    }
    func scannerDevice(_ scanner: ICScannerDevice, didCompleteScanWithError error: (any Error)?) {
        print("SCAN: \(error.map { String(describing: $0) } ?? "completed")")
        scanFinished = true
        scanSucceeded = error == nil
    }
}

let scanRequested = CommandLine.arguments.contains("--scan")
let outputDirectory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("--") }) ?? NSTemporaryDirectory())
let expectedName = scanRequested ? "prototype test" : "HP LaserJet M1132"
let delegate = ScannerBrowser(scanRequested: scanRequested, outputDirectory: outputDirectory, expectedName: expectedName)
let browser = ICDeviceBrowser()
browser.delegate = delegate
browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue:
    ICDeviceTypeMask.scanner.rawValue | ICDeviceLocationTypeMask.local.rawValue |
    ICDeviceLocationTypeMask.shared.rawValue | ICDeviceLocationTypeMask.bonjour.rawValue)!
browser.start()
let deadline = Date().addingTimeInterval(scanRequested ? 120 : 20)
while Date() < deadline && (scanRequested ? !delegate.scanFinished : !delegate.sessionFinished) {
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
}
browser.stop()
guard delegate.found && delegate.sessionOpened && (!scanRequested || delegate.scanSucceeded) else {
    fputs("ImageCaptureCore did not discover the local eSCL scanner.\n", stderr)
    exit(1)
}
