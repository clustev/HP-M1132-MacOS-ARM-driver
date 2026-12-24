// SPDX-License-Identifier: GPL-2.0-or-later
//
// Based on scanner/m1132-escl.swift from
// https://github.com/tema-mazy/apple-silicon-hp-mf1132.
// Local changes made 2026-12-24: LocalOnly Bonjour and loopback binding,
// stricter eSCL validation, A4 padding, job cleanup and ImageCaptureCore tests.
// See THIRD_PARTY.md and LICENSE-GPL-2.0-or-later.
//
// m1132-escl - eSCL (AirScan) scanner service for the USB-attached
// HP LaserJet Professional M1132 MFP. Native arm64, Apple frameworks only.
//
// It drives the scanner over USB and publishes it on this Mac as an eSCL
// scanner (_uscan._tcp), so NAPS2 (ESCL or Apple driver), Image Capture and
// Preview can use it without HP's Intel-only scanner module.
//
// USB protocol: "PROTOCOL.md" of https://github.com/F1f0mp4/m1132-scan
// (Filip Tarcala, MIT), derived from HP's macOS driver. This is an independent
// implementation of that description.
//
//   m1132-escl [--port N]
//
// Build: swiftc -O -framework IOUSBHost -o m1132-escl m1132-escl.swift

import CoreGraphics
import Foundation
import IOKit
import IOUSBHost
import ImageIO
import Network

// MARK: - Constants

let usbVendor = 0x03F0, usbProduct = 0x042A
let magic: UInt32 = 0x4153_5001             // "ASP\x01"
let glassRight: UInt32 = 850                 // 1/100 inch, glass is 8.50 x 11.22 in
let glassBottom: UInt32 = 1122
let advertisedWidth: UInt32 = 2550           // eSCL units: 8.50 in
let advertisedHeight: UInt32 = 3508          // eSCL A4; bottom 0.47 in is white-padded
let resolutions: [UInt32] = [150, 300, 600]  // 1200 dpi is untested on the device
let makeAndModel = "HP LaserJet Professional M1132 MFP"
var serviceName = "HP LaserJet M1132 MFP USB"
let scannerUUID = "4d313133-3200-4e61-b769-766561726d36"
var simulateScans = false

@_silgen_name("m1132_publish_local_escl")
func publishLocalESCL(_ name: UnsafePointer<CChar>, _ uuid: UnsafePointer<CChar>, _ port: UInt16) -> Int32

func log(_ s: String) {
    let t = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write("\(t) \(s)\n".data(using: .utf8)!)
}

struct ScanError: Error, CustomStringConvertible { let description: String }

func be32(_ d: Data, _ off: Int) -> UInt32 {
    var v: UInt32 = 0
    for i in 0..<4 { v = v << 8 | UInt32(d[d.startIndex + off + i]) }
    return v
}

func appendBE32(_ d: inout Data, _ v: UInt32) {
    withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) }
}

/// 32-byte message header: magic, id, param1, param2, status, length, 0, 0.
func message(_ id: UInt32, length: UInt32 = 0) -> Data {
    var d = Data()
    for v in [magic, id, 0, 0, 0, length, 0, 0] { appendBE32(&d, v) }
    return d
}

// MARK: - USB transport

final class USBScanner {
    let iface: IOUSBHostInterface
    let pipeOut: IOUSBHostPipe
    let pipeIn: IOUSBHostPipe
    var buffered = Data()   // the IN pipe is a byte stream, keep surplus bytes
    private let sendLock = NSLock()

    init() throws {
        // The scan interface is the vendor-specific one (class/subclass/protocol FF/FF/FF).
        let match = IOUSBHostInterface.__createMatchingDictionary(
            withVendorID: NSNumber(value: usbVendor), productID: NSNumber(value: usbProduct),
            bcdDevice: nil, interfaceNumber: nil, configurationValue: nil,
            interfaceClass: 0xFF, interfaceSubclass: 0xFF, interfaceProtocol: 0xFF,
            speed: nil, productIDArray: nil).takeRetainedValue()
        let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard service != 0 else { throw ScanError(description: "scanner not found (printer off or unplugged?)") }
        defer { IOObjectRelease(service) }
        iface = try IOUSBHostInterface(__ioService: service, options: [], queue: nil, interestHandler: nil)

        // First bulk OUT and bulk IN endpoint of this interface (alternate setting 0).
        let number = iface.interfaceDescriptor.pointee.bInterfaceNumber
        let config = UnsafeRawPointer(iface.configurationDescriptor)
        let total = Int(iface.configurationDescriptor.pointee.wTotalLength)
        var off = 0, inInterface = false
        var outAddr: UInt8?, inAddr: UInt8?
        while off + 2 <= total {
            let len = Int(config.load(fromByteOffset: off, as: UInt8.self))
            let type = config.load(fromByteOffset: off + 1, as: UInt8.self)
            guard len >= 2, len <= total - off else { throw ScanError(description: "invalid USB descriptor") }
            if type == 4 && len >= 4 {          // interface descriptor
                inInterface = config.load(fromByteOffset: off + 2, as: UInt8.self) == number
                    && config.load(fromByteOffset: off + 3, as: UInt8.self) == 0
            } else if type == 5 && len >= 4 && inInterface {   // endpoint descriptor
                let addr = config.load(fromByteOffset: off + 2, as: UInt8.self)
                if config.load(fromByteOffset: off + 3, as: UInt8.self) & 3 == 2 {   // bulk
                    if addr & 0x80 == 0 { outAddr = outAddr ?? addr } else { inAddr = inAddr ?? addr }
                }
            }
            off += len
        }
        guard let o = outAddr, let i = inAddr else { throw ScanError(description: "no bulk endpoints on the scan interface") }
        pipeOut = try iface.copyPipe(withAddress: Int(o))
        pipeIn = try iface.copyPipe(withAddress: Int(i))
    }

    deinit { iface.destroy() }

    func send(_ d: Data) throws {
        sendLock.lock(); defer { sendLock.unlock() }
        var n = 0
        try pipeOut.__sendIORequest(with: NSMutableData(data: d), bytesTransferred: &n, completionTimeout: 5)
        guard n == d.count else { throw ScanError(description: "short USB write \(n)/\(d.count)") }
    }

    /// One bulk IN transfer, nil on timeout.
    private func transfer(timeout: TimeInterval) throws -> Data? {
        let buf = NSMutableData(length: 65536)!
        var n = 0
        do {
            try pipeIn.__sendIORequest(with: buf, bytesTransferred: &n, completionTimeout: timeout)
        } catch let e as NSError where e.code == Int(kIOReturnTimeout) || e.code == Int(kIOReturnAborted) {
            return nil
        }
        return Data(bytes: buf.bytes, count: n)
    }

    func read(_ count: Int, timeout: TimeInterval = 60) throws -> Data {
        let deadline = Date().addingTimeInterval(timeout)
        while buffered.count < count {
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { throw ScanError(description: "scanner timeout") }
            if let c = try transfer(timeout: left) { buffered.append(c) }
        }
        let out = Data(buffered.prefix(count))
        buffered.removeFirst(count)
        return out
    }

    /// Discard whatever arrives within `timeout`.
    func drain(timeout: TimeInterval) throws {
        buffered.removeAll()
        let deadline = Date().addingTimeInterval(timeout)
        while deadline.timeIntervalSinceNow > 0, try transfer(timeout: deadline.timeIntervalSinceNow) != nil {}
    }

    /// Send a command and read its 32-byte reply; returns (status, payload length).
    func command(_ id: UInt32, payload: Data = Data()) throws -> (status: UInt32, length: UInt32) {
        var d = message(id, length: UInt32(payload.count))
        d.append(payload)
        try send(d)
        let r = try read(32, timeout: 10)
        guard be32(r, 0) == magic, be32(r, 4) == id else { throw ScanError(description: "bad reply to command 0x\(String(id, radix: 16))") }
        return (be32(r, 16), be32(r, 20))
    }
}

func scannerInterfacePresent() -> Bool {
    let match = IOUSBHostInterface.__createMatchingDictionary(
        withVendorID: NSNumber(value: usbVendor), productID: NSNumber(value: usbProduct),
        bcdDevice: nil, interfaceNumber: nil, configurationValue: nil,
        interfaceClass: 0xFF, interfaceSubclass: 0xFF, interfaceProtocol: 0xFF,
        speed: nil, productIDArray: nil).takeRetainedValue()
    let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
    guard service != 0 else { return false }
    IOObjectRelease(service)
    return true
}

/// A read-only first-contact probe. It does not reset settings or start the lamp.
func probeScanner() throws -> [UInt32] {
    let scanner = try USBScanner()
    try scanner.send(message(0x15))
    try scanner.drain(timeout: 1.5)
    var locked = false
    for _ in 0..<30 {
        if try scanner.command(0x00).status == 0 { locked = true; break }
        Thread.sleep(forTimeInterval: 1)
    }
    guard locked else { throw ScanError(description: "scanner busy (lock refused)") }
    defer { if locked { _ = try? scanner.command(0x01) } }
    let response = try scanner.command(0x06)
    guard response.status == 0, response.length == 100 else {
        throw ScanError(description: "cannot read scanner settings")
    }
    let block = try scanner.read(100)
    let settings = (0..<25).map { be32(block, $0 * 4) }
    let unlock = try scanner.command(0x01)
    locked = false
    guard unlock.status == 0 else { throw ScanError(description: "scanner unlock failed") }
    return settings
}

// MARK: - Scan engine

enum ColorMode: String { case rgb = "RGB24", gray = "Grayscale8", bw = "BlackAndWhite1" }

struct ScanParams {
    var dpi: UInt32 = 300
    var mode = ColorMode.rgb
    // eSCL coordinates are 1/300 inch; conversion to device coordinates happens
    // only when constructing the M1132's 1/100-inch USB settings block.
    var left: UInt32 = 0, top: UInt32 = 0
    var width = advertisedWidth, height = advertisedHeight
}

struct RawImage {
    var width: Int, height: Int, channels: Int, dpi: Int
    var requestedWidth: Int, requestedHeight: Int
    var pixels: Data
}

final class CancelToken {
    private let lock = NSLock()
    private var value = false
    private var handler: (() -> Void)?
    var cancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return value
    }
    func cancel() {
        lock.lock()
        let action = value ? nil : handler
        value = true
        handler = nil
        lock.unlock()
        action?()
    }
    func setHandler(_ action: (() -> Void)?) {
        lock.lock()
        let runNow = value && action != nil
        handler = value ? nil : action
        lock.unlock()
        if runNow { action?() }
    }
}


/// One flatbed scan. Session order as HP's driver: lock, reset defaults, read
/// back, edit resolution/window/colour, write, start, read the packet stream.
func scan(_ p: ScanParams, cancel: CancelToken) throws -> RawImage {
    guard !cancel.cancelled else { throw ScanError(description: "cancelled") }
    if simulateScans {
        let width = max(Int(p.width) * Int(p.dpi) / 300, 1)
        let height = max(Int(p.height) * Int(p.dpi) / 300, 1)
        let channels = p.mode == .rgb ? 3 : 1
        guard width <= 12000, height <= 12000, width <= Int.max / channels / height else {
            throw ScanError(description: "simulated scan dimensions are too large")
        }
        var pixels = Data(count: width * height * channels)
        pixels.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            guard let p = bytes.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for y in 0..<height {
                for x in 0..<width {
                    let bar = min(x * 8 / max(width, 1), 7)
                    let rgb: (UInt8, UInt8, UInt8) = [
                        (255, 0, 0), (255, 128, 0), (255, 255, 0), (0, 255, 0),
                        (0, 255, 255), (0, 0, 255), (128, 0, 255), (255, 255, 255)
                    ][bar]
                    let i = (y * width + x) * channels
                    if channels == 3 {
                        p[i] = rgb.0; p[i + 1] = rgb.1; p[i + 2] = rgb.2
                    } else {
                        p[i] = UInt8((Int(rgb.0) + Int(rgb.1) + Int(rgb.2)) / 3)
                    }
                }
            }
        }
        return RawImage(width: width, height: height, channels: channels, dpi: Int(p.dpi),
                        requestedWidth: width, requestedHeight: height, pixels: pixels)
    }
    let s = try USBScanner()

    try s.send(message(0x15))                        // fire-and-forget before the lock
    try s.drain(timeout: 1)
    var locked = false
    for _ in 0..<30 {
        guard !cancel.cancelled else { throw ScanError(description: "cancelled") }
        if try s.command(0x00).status == 0 { locked = true; break }
        Thread.sleep(forTimeInterval: 1)
    }
    guard locked else { throw ScanError(description: "scanner busy (lock refused)") }
    defer { _ = try? s.command(0x01) }               // unlock

    guard !cancel.cancelled else { throw ScanError(description: "cancelled") }
    guard try s.command(0x08).status == 0 else { throw ScanError(description: "default settings refused") }
    guard !cancel.cancelled else { throw ScanError(description: "cancelled") }
    let g = try s.command(0x06)
    guard g.status == 0, g.length == 100 else { throw ScanError(description: "cannot read settings") }
    let block = try s.read(100)
    var v = (0..<25).map { be32(block, $0 * 4) }

    // Fields: 3 resolution, 16-19 window top/left/bottom/right, 20-23 scannable
    // area, 24 colour type (1 colour, 0 grey; black & white is grey + threshold).
    // The firmware overstates the glass length, so clamp to the real glass.
    let maxRight = min(v[23], glassRight), maxBottom = min(v[22], glassBottom)
    guard v[21] < maxRight, v[20] < maxBottom else {
        throw ScanError(description: "invalid scanner bounds")
    }
    func toHundredths(_ value: UInt32) -> UInt32 { (value + 1) / 3 }
    v[3] = p.dpi
    v[17] = min(v[21] + toHundredths(p.left), maxRight - 1)
    v[16] = min(v[20] + toHundredths(p.top), maxBottom - 1)
    v[19] = min(v[17] + max(toHundredths(p.width), 1), maxRight)
    v[18] = min(v[16] + max(toHundredths(p.height), 1), maxBottom)
    v[24] = p.mode == .rgb ? 1 : 0
    var newBlock = Data()
    for x in v { appendBE32(&newBlock, x) }
    guard !cancel.cancelled else { throw ScanError(description: "cancelled") }
    guard try s.command(0x07, payload: newBlock).status == 0 else { throw ScanError(description: "scan settings refused") }

    let channels = p.mode == .rgb ? 3 : 1
    var width = Int(v[19] - v[17]) * Int(p.dpi) / 100
    let rows = Int(v[18] - v[16]) * Int(p.dpi) / 100
    let requestedWidth = max(Int(p.width) * Int(p.dpi) / 300, 1)
    let requestedHeight = max(Int(p.height) * Int(p.dpi) / 300, 1)
    var pixels = Data(capacity: width * rows * channels)
    var carry = Data()

    guard !cancel.cancelled else { throw ScanError(description: "cancelled") }
    guard try s.command(0x02).status == 0 else { throw ScanError(description: "scan start refused") }
    cancel.setHandler {
        do { try s.send(message(0x03)) }
        catch { log("cancel request failed: \(error)") }
    }
    defer { cancel.setHandler(nil) }
    var open = true
    defer {
        if open {                                     // error mid-scan: stop the head
            try? s.send(message(0x03))
            try? s.drain(timeout: 5)
        }
    }

    while true {
        let h = try s.read(32, timeout: 60)
        guard be32(h, 0) == magic else { throw ScanError(description: "lost sync with the scanner") }
        let id = be32(h, 4)
        let len = Int(be32(h, 20))
        guard len <= 16 * 1024 * 1024, id != 0x05 || len >= 24 else {
            throw ScanError(description: "invalid scanner packet length")
        }
        let body = len > 0 ? try s.read(len, timeout: 60) : Data()

        switch id {
        case 0x05:                                    // image data: 24-byte data header + lines
            let type = be32(body, 0), stride = Int(be32(body, 20))
            guard be32(body, 12) == 1, (type == 10 && channels == 3) || (type == 6 && channels == 1) else {
                throw ScanError(description: "unexpected image data type \(type)")
            }
            guard stride > 0, stride <= 8192 else { throw ScanError(description: "invalid scanner stride") }
            if stride < width {                       // firmware rounds rows to 16 px
                guard pixels.isEmpty else { throw ScanError(description: "row width changed mid-scan") }
                width = stride
            }
            carry.append(body.dropFirst(24))
            // Colour rows arrive as three lines of `stride` bytes in the order
            // B, R, G (not R, G, B: that shows up as a 120 degree hue shift);
            // grey as one line.
            let rowBytes = stride * channels
            let whole = carry.count / rowBytes
            guard pixels.count + whole * width * channels <= (rows + 64) * width * channels else {
                throw ScanError(description: "too many scanner rows")
            }
            var out = [UInt8](repeating: 0, count: whole * width * channels)
            carry.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                for y in 0..<whole {
                    let base = y * rowBytes, dst = y * width * channels
                    for x in 0..<width {
                        for c in 0..<channels {
                            let line = channels == 3 ? (c + 1) % 3 : 0   // R<-line 1, G<-line 2, B<-line 0
                            out[dst + x * channels + c] = src[base + line * stride + x]
                        }
                    }
                }
            }
            pixels.append(contentsOf: out)
            carry.removeFirst(whole * rowBytes)
        case 0x18:                                    // e_NewScanPage needs an ack
            try s.send(message(0x18))
        case 0x0C:                                    // e_EndJob
            open = false
            if cancel.cancelled { throw ScanError(description: "cancelled") }
            let got = min(pixels.count / (width * channels), rows)
            guard got > 0 else { throw ScanError(description: "empty scan") }
            pixels.removeSubrange((got * width * channels)...)
            return RawImage(width: width, height: got, channels: channels, dpi: Int(p.dpi),
                            requestedWidth: requestedWidth, requestedHeight: requestedHeight, pixels: pixels)
        case 0x04:                                    // e_AbortScanJob
            open = false
            throw ScanError(description: cancel.cancelled ? "cancelled" : "scanner aborted the scan")
        case 0x09, 0x0A, 0x0B, 0x0D, 0x0E:            // job/sheet/page start and end
            break
        default:
            throw ScanError(description: "unexpected packet 0x\(String(id, radix: 16))")
        }
    }
}

// MARK: - Output formats

func fitToRequestedArea(_ img: RawImage) throws -> RawImage {
    let targetWidth = max(img.requestedWidth, 1)
    let targetHeight = max(img.requestedHeight, 1)
    let stride = targetWidth * img.channels
    guard targetWidth <= 12000, targetHeight <= 12000,
          stride <= Int.max / targetHeight else { throw ScanError(description: "scan output dimensions are too large") }
    var pixels = Data(repeating: 255, count: stride * targetHeight)
    let copyWidth = min(img.width, targetWidth) * img.channels
    let copyHeight = min(img.height, targetHeight)
    if copyWidth > 0 && copyHeight > 0 {
        for y in 0..<copyHeight {
            let sourceStart = y * img.width * img.channels
            let destStart = y * stride
            pixels.replaceSubrange(destStart..<(destStart + copyWidth),
                                   with: img.pixels[sourceStart..<(sourceStart + copyWidth)])
        }
    }
    return RawImage(width: targetWidth, height: targetHeight, channels: img.channels,
                    dpi: img.dpi, requestedWidth: targetWidth, requestedHeight: targetHeight, pixels: pixels)
}

func cgImage(_ img: RawImage, mode: ColorMode) throws -> CGImage {
    var pixels = img.pixels
    if mode == .bw {                                  // threshold like HP's driver
        pixels.withUnsafeMutableBytes { (b: UnsafeMutableRawBufferPointer) in
            for i in 0..<b.count { b[i] = b[i] >= 128 ? 255 : 0 }
        }
    }
    let space = img.channels == 3 ? CGColorSpace(name: CGColorSpace.sRGB)! : CGColorSpaceCreateDeviceGray()
    guard let provider = CGDataProvider(data: pixels as CFData),
          let cg = CGImage(width: img.width, height: img.height, bitsPerComponent: 8, bitsPerPixel: 8 * img.channels,
                           bytesPerRow: img.width * img.channels, space: space,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    else { throw ScanError(description: "cannot build image \(img.width)x\(img.height)") }
    return cg
}

func encode(_ cg: CGImage, uti: String, dpi: Int) throws -> Data {
    let out = NSMutableData()
    guard let dst = CGImageDestinationCreateWithData(out as CFMutableData, uti as CFString, 1, nil) else {
        throw ScanError(description: "no encoder for \(uti)")
    }
    let props: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi,
                                  kCGImageDestinationLossyCompressionQuality: 0.9]
    CGImageDestinationAddImage(dst, cg, props as CFDictionary)
    guard CGImageDestinationFinalize(dst) else { throw ScanError(description: "\(uti) encoding failed") }
    return out as Data
}

/// Encode a scan as the eSCL document format the client asked for.
func document(_ img: RawImage, mode: ColorMode, format: String) throws -> (Data, String) {
    let cg = try cgImage(fitToRequestedArea(img), mode: mode)
    switch format {
    case "image/png":
        return (try encode(cg, uti: "public.png", dpi: img.dpi), format)
    case "application/pdf":
        // Embed the page as JPEG; CoreGraphics keeps the DCT data as is.
        let jpeg = try encode(cg, uti: "public.jpeg", dpi: img.dpi)
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let page = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw ScanError(description: "pdf page failed") }
        let out = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: Double(cg.width) * 72 / Double(img.dpi),
                         height: Double(cg.height) * 72 / Double(img.dpi))
        guard let consumer = CGDataConsumer(data: out as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw ScanError(description: "pdf failed") }
        ctx.beginPDFPage(nil)
        ctx.draw(page, in: box)
        ctx.endPDFPage()
        ctx.closePDF()
        return (out as Data, format)
    default:
        return (try encode(cg, uti: "public.jpeg", dpi: img.dpi), "image/jpeg")
    }
}

// MARK: - eSCL jobs

final class Job {
    let id = UUID().uuidString.lowercased()
    let startedAt = Date()
    let params: ScanParams
    let format: String
    let cancel = CancelToken()
    let done = DispatchGroup()
    var state = "Processing"          // Processing, Completed, Aborted
    var result: (Data, String)?
    var delivered = false
    var finishedAt: Date?
    init(params: ScanParams, format: String) { self.params = params; self.format = format }
}

let jobsLock = NSLock()
var jobs: [String: Job] = [:]
var jobOrder: [String] = []
let scanQueue = DispatchQueue(label: "m1132-escl.scan")

func pruneJobsLocked() {
    let cutoff = Date().addingTimeInterval(-300)
    let expired = jobs.compactMap { id, job in
        job.state != "Processing" && (job.finishedAt ?? .distantPast) < cutoff ? id : nil
    }
    for id in expired {
        jobs.removeValue(forKey: id)?.result = nil
    }
    jobOrder.removeAll { jobs[$0] == nil }
}

func scheduleExpiry(_ job: Job) {
    DispatchQueue.global().asyncAfter(deadline: .now() + 300) {
        jobsLock.lock()
        if jobs[job.id] === job && job.state != "Processing" {
            job.result = nil
            jobs.removeValue(forKey: job.id)
            jobOrder.removeAll { $0 == job.id }
        }
        jobsLock.unlock()
    }
}

func startJob(_ job: Job) -> Bool {
    jobsLock.lock()
    pruneJobsLocked()
    guard !jobs.values.contains(where: { $0.state == "Processing" }) else {
        jobsLock.unlock()
        return false
    }
    job.done.enter()
    jobs[job.id] = job
    jobOrder.append(job.id)
    while jobOrder.count > 10 {
        let old = jobOrder.removeFirst()
        if jobs[old]?.state != "Processing" { jobs.removeValue(forKey: old)?.result = nil }
    }
    jobsLock.unlock()
    scanQueue.async {
        let p = job.params
        log("job \(job.id): \(p.mode.rawValue) \(p.dpi) dpi, eSCL region \(p.left),\(p.top) \(p.width)x\(p.height), \(job.format)")
        do {
            let img = try scan(p, cancel: job.cancel)
            let result = try document(img, mode: p.mode, format: job.format)
            jobsLock.lock()
            if job.cancel.cancelled {
                job.result = nil
                job.state = "Canceled"
            } else {
                job.result = result
                job.state = "Completed"
            }
            job.finishedAt = Date()
            jobsLock.unlock()
            log("job \(job.id): done, \(img.width)x\(img.height) px, \(result.0.count) bytes")
        } catch {
            log("job \(job.id): \(error)")
            jobsLock.lock()
            job.state = job.cancel.cancelled ? "Canceled" : "Aborted"
            job.finishedAt = Date()
            jobsLock.unlock()
        }
        job.done.leave()
        scheduleExpiry(job)
    }
    return true
}

// MARK: - eSCL XML

let xmlHead = """
<?xml version="1.0" encoding="UTF-8"?>
"""
let ns = "xmlns:scan=\"http://schemas.hp.com/imaging/escl/2011/05/03\" xmlns:pwg=\"http://www.pwg.org/schemas/2010/12/sm\""

func capabilitiesXML() -> String {
    let res = resolutions.map {
        "<scan:DiscreteResolution><scan:XResolution>\($0)</scan:XResolution><scan:YResolution>\($0)</scan:YResolution></scan:DiscreteResolution>"
    }.joined()
    let formats = ["image/jpeg", "application/pdf", "image/png"]
    let fmt = formats.map { "<pwg:DocumentFormat>\($0)</pwg:DocumentFormat>" }.joined()
        + formats.map { "<scan:DocumentFormatExt>\($0)</scan:DocumentFormatExt>" }.joined()
    return xmlHead + """
    <scan:ScannerCapabilities \(ns)>
    <pwg:Version>2.63</pwg:Version>
    <pwg:MakeAndModel>\(makeAndModel)</pwg:MakeAndModel>
    <pwg:SerialNumber>M1132-\(scannerUUID.prefix(12))</pwg:SerialNumber>
    <scan:UUID>\(scannerUUID)</scan:UUID>
    <scan:Platen><scan:PlatenInputCaps>
    <scan:MinWidth>16</scan:MinWidth><scan:MaxWidth>\(advertisedWidth)</scan:MaxWidth>
    <scan:MinHeight>16</scan:MinHeight><scan:MaxHeight>\(advertisedHeight)</scan:MaxHeight>
    <scan:MaxScanRegions>1</scan:MaxScanRegions>
    <scan:SettingProfiles><scan:SettingProfile>
    <scan:ColorModes><scan:ColorMode>RGB24</scan:ColorMode><scan:ColorMode>Grayscale8</scan:ColorMode><scan:ColorMode>BlackAndWhite1</scan:ColorMode></scan:ColorModes>
    <scan:DocumentFormats>\(fmt)</scan:DocumentFormats>
    <scan:SupportedResolutions><scan:DiscreteResolutions>\(res)</scan:DiscreteResolutions></scan:SupportedResolutions>
    <scan:ColorSpaces><scan:ColorSpace>sRGB</scan:ColorSpace></scan:ColorSpaces>
    </scan:SettingProfile></scan:SettingProfiles>
    <scan:SupportedIntents><scan:Intent>Document</scan:Intent><scan:Intent>TextAndGraphic</scan:Intent><scan:Intent>Photo</scan:Intent><scan:Intent>Preview</scan:Intent></scan:SupportedIntents>
    <scan:MaxOpticalXResolution>600</scan:MaxOpticalXResolution><scan:MaxOpticalYResolution>600</scan:MaxOpticalYResolution>
    </scan:PlatenInputCaps></scan:Platen>
    </scan:ScannerCapabilities>
    """
}

func statusXML() -> String {
    jobsLock.lock(); defer { jobsLock.unlock() }
    pruneJobsLocked()
    let busy = jobs.values.contains { $0.state == "Processing" }
    let list = jobOrder.compactMap { jobs[$0] }.map { j in
        "<scan:JobInfo><pwg:JobUri>/eSCL/ScanJobs/\(j.id)</pwg:JobUri><pwg:JobUuid>\(j.id)</pwg:JobUuid>"
            + "<scan:Age>\(Int(Date().timeIntervalSince(j.startedAt)))</scan:Age><pwg:ImagesCompleted>\(j.state == "Completed" ? 1 : 0)</pwg:ImagesCompleted>"
            + "<pwg:ImagesToTransfer>\(j.state == "Completed" && !j.delivered ? 1 : 0)</pwg:ImagesToTransfer>"
            + "<pwg:JobState>\(j.state)</pwg:JobState></scan:JobInfo>"
    }.joined()
    return xmlHead + """
    <scan:ScannerStatus \(ns)><pwg:Version>2.63</pwg:Version><pwg:State>\(busy ? "Processing" : "Idle")</pwg:State><scan:Jobs>\(list)</scan:Jobs></scan:ScannerStatus>
    """
}

/// Collects the text of ScanSettings elements by local name (namespaces stripped).
final class SettingsParser: NSObject, XMLParserDelegate {
    var values: [String: String] = [:]
    private var text = ""
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) { text = "" }
    func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty && values[name] == nil { values[name] = t }
        text = ""
    }
}

func parseScanSettings(_ body: Data) throws -> (ScanParams, String) {
    let delegate = SettingsParser()
    let parser = XMLParser(data: body)
    parser.shouldProcessNamespaces = true
    parser.shouldResolveExternalEntities = false
    parser.delegate = delegate
    guard parser.parse() else { throw ScanError(description: "invalid eSCL ScanSettings XML") }
    let v = delegate.values
    var p = ScanParams()
    guard let xResolution = v["XResolution"].flatMap(UInt32.init),
          let yResolution = v["YResolution"].flatMap(UInt32.init),
          xResolution == yResolution, resolutions.contains(xResolution) else {
        throw ScanError(description: "unsupported eSCL resolution")
    }
    p.dpi = xResolution
    guard let mode = v["ColorMode"].flatMap(ColorMode.init(rawValue:)) else {
        throw ScanError(description: "unsupported eSCL color mode")
    }
    p.mode = mode
    func unit(_ key: String, _ fallback: UInt32) throws -> UInt32 {
        guard let raw = v[key] else { return fallback }
        guard let parsed = UInt32(raw) else { throw ScanError(description: "invalid eSCL \(key)") }
        return parsed
    }
    p.left = try unit("XOffset", 0)
    p.top = try unit("YOffset", 0)
    p.width = try unit("Width", advertisedWidth)
    p.height = try unit("Height", advertisedHeight)
    guard p.width > 0, p.height > 0,
          UInt64(p.left) + UInt64(p.width) <= UInt64(advertisedWidth),
          UInt64(p.top) + UInt64(p.height) <= UInt64(advertisedHeight) else {
        throw ScanError(description: "eSCL scan region is outside the platen")
    }
    let format = v["DocumentFormatExt"] ?? v["DocumentFormat"] ?? "image/jpeg"
    guard ["image/jpeg", "image/png", "application/pdf"].contains(format) else {
        throw ScanError(description: "unsupported eSCL document format")
    }
    return (p, format)
}

// MARK: - HTTP server

struct Request { let method: String, path: String, headers: [String: String], body: Data }

func respond(_ c: NWConnection, _ code: Int, _ reason: String, type: String? = nil,
             body: Data = Data(), extra: [String: String] = [:]) {
    var head = "HTTP/1.1 \(code) \(reason)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
    if let t = type { head += "Content-Type: \(t)\r\n" }
    for (k, v) in extra { head += "\(k): \(v)\r\n" }
    var d = (head + "\r\n").data(using: .utf8)!
    d.append(body)
    c.send(content: d, completion: .contentProcessed { _ in c.cancel() })
}

func handle(_ r: Request, _ c: NWConnection) {
    let xml = "text/xml"
    let parts = r.path.split(separator: "/").map(String.init)   // ["eSCL", ...]
    guard parts.first == "eSCL" else { return respond(c, 404, "Not Found") }
    switch (r.method, Array(parts.dropFirst())) {
    case ("GET", ["ScannerCapabilities"]):
        respond(c, 200, "OK", type: xml, body: capabilitiesXML().data(using: .utf8)!)
    case ("GET", ["ScannerStatus"]):
        respond(c, 200, "OK", type: xml, body: statusXML().data(using: .utf8)!)
    case ("POST", ["ScanJobs"]):
        guard r.body.count <= 65536 else { return respond(c, 413, "Content Too Large") }
        let params: ScanParams, format: String
        do { (params, format) = try parseScanSettings(r.body) }
        catch { return respond(c, 400, "Bad Request") }
        let job = Job(params: params, format: format)
        guard startJob(job) else { return respond(c, 503, "Service Unavailable") }
        respond(c, 201, "Created", extra: ["Location": "/eSCL/ScanJobs/\(job.id)"])
    case ("GET", let p) where p.count == 3 && p[0] == "ScanJobs" && p[2] == "NextDocument":
        jobsLock.lock(); let job = jobs[p[1]]; jobsLock.unlock()
        guard let job = job else { return respond(c, 404, "Not Found") }
        job.done.notify(queue: .global()) {
            jobsLock.lock()
            let ready = job.state == "Completed" && !job.delivered ? job.result : nil
            if ready != nil { job.delivered = true; job.result = nil }
            jobsLock.unlock()
            guard let (data, type) = ready else { return respond(c, 404, "Not Found") }
            respond(c, 200, "OK", type: type, body: data)
        }
    case ("DELETE", let p) where p.count == 2 && p[0] == "ScanJobs":
        jobsLock.lock(); let job = jobs[p[1]]; jobsLock.unlock()
        guard let job = job else { return respond(c, 404, "Not Found") }
        jobsLock.lock()
        let running = job.state == "Processing"
        if !running { job.result = nil; job.delivered = true }
        jobsLock.unlock()
        if running {
            job.cancel.cancel()
            jobsLock.lock()
            if job.state != "Processing" { job.state = "Canceled"; job.result = nil; job.delivered = true }
            jobsLock.unlock()
        }
        respond(c, 200, "OK")
    default:
        respond(c, 404, "Not Found")
    }
}

/// eSCL has no authentication. Accept requests only when their peer address
/// belongs to this Mac, including loopback, so other computers cannot fetch jobs.
func isLocal(_ c: NWConnection) -> Bool {
    guard case let .hostPort(host, _) = c.endpoint else { return false }
    let s = "\(host)".components(separatedBy: "%")[0]
    let address = s.hasPrefix("::ffff:") ? String(s.dropFirst(7)) : s
    return address == "127.0.0.1" || address == "::1"
}

let connectionLock = NSLock()
var connectionCount = 0
let maxConnections = 16

func receive(_ c: NWConnection, _ buf: Data) {
    let deadline = DispatchWorkItem { c.cancel() }
    DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: deadline)
    c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, complete, error in
        deadline.cancel()
        var buf = buf
        if let d = data { buf.append(d) }
        if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
            guard end.lowerBound <= 16384 else { return respond(c, 431, "Request Header Fields Too Large") }
            let head = String(decoding: buf[..<end.lowerBound], as: UTF8.self)
            let lines = head.components(separatedBy: "\r\n")
            let first = lines[0].split(separator: " ").map(String.init)
            guard first.count == 3, first[2].hasPrefix("HTTP/1.") else { return respond(c, 400, "Bad Request") }
            var headers: [String: String] = [:]
            for l in lines.dropFirst() {
                if let i = l.firstIndex(of: ":") {
                    headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
                }
            }
            guard headers["transfer-encoding"] == nil else { return respond(c, 501, "Not Implemented") }
            guard let length = Int(headers["content-length"] ?? "0"), length >= 0 else {
                return respond(c, 400, "Bad Request")
            }
            guard length <= 65536 else { return respond(c, 413, "Content Too Large") }
            let body = buf[end.upperBound...]
            if body.count >= length {
                let path = first[1].components(separatedBy: "?")[0]
                return handle(Request(method: first[0], path: path, headers: headers, body: Data(body.prefix(length))), c)
            }
        }
        if complete || error != nil || buf.count > (16 << 10) + 65536 { c.cancel(); return }
        receive(c, buf)
    }
}

// MARK: - Main

var port: UInt16 = 18132
var probeOnly = false
var args = CommandLine.arguments.dropFirst().makeIterator()
while let a = args.next() {
    switch a {
    case "--port":
        guard let value = args.next().flatMap(UInt16.init), value > 0 else { exit(64) }
        port = value
    case "--simulate": simulateScans = true; serviceName = "HP LaserJet M1132 MFP USB (prototype test)"
    case "--probe": probeOnly = true
    default:
        FileHandle.standardError.write("usage: m1132-escl [--port N] [--simulate] [--probe]\n".data(using: .utf8)!)
        exit(2)
    }
}

if probeOnly {
    do {
        let settings = try probeScanner()
        log("USB scan interface probe passed: current dpi=\(settings[3]), color type=\(settings[24]); settings read and unlocked")
        exit(0)
    } catch {
        log("USB scan interface probe failed: \(error)")
        exit(1)
    }
}

if !simulateScans && !scannerInterfacePresent() {
    log("M1132 USB scan interface not present; eSCL service not started")
    exit(78)
}

let tcpPort = NWEndpoint.Port(rawValue: port)!
let parameters = NWParameters.tcp
parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: tcpPort)
let listener = try NWListener(using: parameters)
listener.newConnectionHandler = { c in
    guard isLocal(c) else { log("refused non-local client \(c.endpoint)"); c.cancel(); return }
    connectionLock.lock()
    let accepted = connectionCount < maxConnections
    if accepted { connectionCount += 1 }
    connectionLock.unlock()
    guard accepted else { c.cancel(); return }
    let releaseLock = NSLock()
    var released = false
    c.stateUpdateHandler = { state in
        guard case .cancelled = state else { return }
        releaseLock.lock()
        let shouldRelease = !released
        released = true
        releaseLock.unlock()
        if shouldRelease { connectionLock.lock(); connectionCount -= 1; connectionLock.unlock() }
    }
    c.start(queue: .global())
    receive(c, Data())
}
listener.stateUpdateHandler = { state in
    switch state {
    case .ready:
        let rc = serviceName.withCString { name in
            scannerUUID.withCString { uuid in publishLocalESCL(name, uuid, port) }
        }
        guard rc == 0 else { log("local Bonjour registration failed: \(rc)"); exit(1) }
        log("loopback-only eSCL scanner \"\(serviceName)\" on port \(port)")
    case .failed(let e): log("listener failed: \(e)"); exit(1)
    default: break
    }
}
listener.start(queue: .main)
dispatchMain()

