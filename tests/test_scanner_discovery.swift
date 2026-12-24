// Lists scanners exposed to the same ImageCaptureCore browser used by
// Preview and Image Capture.
import Foundation
import ImageCaptureCore
import Darwin

func log(_ message: String) {
    FileHandle.standardOutput.write(Data((message + "\n").utf8))
}

final class ScannerBrowser: NSObject, ICDeviceBrowserDelegate, ICScannerDeviceDelegate {
    let scanRequested: Bool
    let outputDirectory: URL
    let expectedName: String
    let resolution: Int
    let pixelDataType: ICScannerPixelDataType
    var found = false
    var sessionOpened = false
    var sessionFinished = false
    var scanFinished = false
    var scanSucceeded = false
    init(scanRequested: Bool, outputDirectory: URL, expectedName: String,
         resolution: Int, pixelDataType: ICScannerPixelDataType) {
        self.scanRequested = scanRequested
        self.outputDirectory = outputDirectory
        self.expectedName = expectedName
        self.resolution = resolution
        self.pixelDataType = pixelDataType
    }
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        let name = device.name ?? "?"
        log("DEVICE: \(name) type=\(device.type.rawValue) transport=\(device.transportType ?? "?") moreComing=\(moreComing)")
        guard device.type.rawValue & ICDeviceTypeMask.scanner.rawValue != 0,
              !found, name == expectedName, let scanner = device as? ICScannerDevice else { return }
        found = true
        scanner.delegate = self
        scanner.requestOpenSession()
    }
    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        log("REMOVED: \(device.name ?? "?") moreGoing=\(moreGoing)")
    }
    func didRemove(_ device: ICDevice) {}
    func device(_ device: ICDevice, didOpenSessionWithError error: (any Error)?) {
        log("SESSION: \(error.map { String(describing: $0) } ?? "opened")")
        sessionFinished = true
        if error == nil { sessionOpened = true }
        else if scanRequested { scanFinished = true }
    }
    func device(_ device: ICDevice, didCloseSessionWithError error: (any Error)?) {}
    func scannerDevice(_ scanner: ICScannerDevice, didSelect functionalUnit: ICScannerFunctionalUnit, error: (any Error)?) {
        let resolutions = functionalUnit.supportedResolutions.map(String.init).joined(separator: ",")
        log("UNIT: \(functionalUnit.type.rawValue) resolutions=\(resolutions) size=\(functionalUnit.physicalSize) error=\(error.map { String(describing: $0) } ?? "none")")
        if error != nil { scanFinished = scanRequested; return }
        guard scanRequested else { return }
        functionalUnit.resolution = resolution
        functionalUnit.pixelDataType = pixelDataType
        functionalUnit.bitDepth = pixelDataType == .BW ? .depth1Bit : .depth8Bits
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
        log("SAVED: \(url.path)")
    }
    func scannerDevice(_ scanner: ICScannerDevice, didCompleteScanWithError error: (any Error)?) {
        log("SCAN: \(error.map { String(describing: $0) } ?? "completed")")
        scanFinished = true
        scanSucceeded = error == nil
    }
}

let scanRequested = CommandLine.arguments.contains("--scan")
var arguments = CommandLine.arguments.dropFirst().makeIterator()
var destination: String?
while let arg = arguments.next() {
    if arg == "--dpi" || arg == "--mode" { guard arguments.next() != nil else { exit(64) } }
    else if !arg.hasPrefix("--") { destination = arg }
}
let outputDirectory = URL(fileURLWithPath: destination ?? NSTemporaryDirectory(), isDirectory: true)
let expectedName = CommandLine.arguments.contains("--prototype-test") ? "HP LaserJet M1132 MFP USB (prototype test)" : "HP LaserJet M1132 MFP USB"
func option(_ name: String, default fallback: String) -> String {
    guard let index = CommandLine.arguments.firstIndex(of: name), index + 1 < CommandLine.arguments.count else {
        return fallback
    }
    return CommandLine.arguments[index + 1]
}
let resolution = Int(option("--dpi", default: "150")) ?? 150
let mode: ICScannerPixelDataType
switch option("--mode", default: "rgb").lowercased() {
case "bw": mode = .BW
case "gray": mode = .gray
default: mode = .RGB
}
let delegate = ScannerBrowser(scanRequested: scanRequested, outputDirectory: outputDirectory,
                              expectedName: expectedName, resolution: resolution, pixelDataType: mode)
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
