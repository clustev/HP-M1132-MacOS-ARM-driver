// SPDX-License-Identifier: GPL-2.0-or-later
// Keeps the native eSCL service aligned with USB attach/detach notifications.
import Foundation
import IOKit
import IOUSBHost

private let usbVendor = 0x03F0
private let usbProduct = 0x042A
private let usbClass = 0xFF
private let serviceIsTerminated: UInt32 = 0xE000_0210 // kIOMessageServiceIsTerminated

private func log(_ message: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
    FileHandle.standardError.write(Data(line.utf8))
}

private func watcher(_ context: UnsafeMutableRawPointer?) -> USBWatcher? {
    guard let context else { return nil }
    return Unmanaged<USBWatcher>.fromOpaque(context).takeUnretainedValue()
}

private func usbMatched(_ context: UnsafeMutableRawPointer?, _ iterator: io_iterator_t) {
    watcher(context)?.matched(iterator)
}

private func usbInterest(_ context: UnsafeMutableRawPointer?, _ service: io_service_t,
                         _ messageType: natural_t, _ messageArgument: UnsafeMutableRawPointer?) {
    watcher(context)?.interest(service, messageType: messageType)
}

final class USBWatcher {
    private let scannerPath: String
    private var notificationPort: IONotificationPortRef?
    private var matchingIterator: io_iterator_t = 0
    private var matchingServices = Set<UInt64>()
    private var interestPorts: [UInt64: io_object_t] = [:]
    private var serviceProcess: Process?
    private var restartAttempts = 0
    private var shuttingDown = false
    private var signalSources: [DispatchSourceSignal] = []
    private let lock = NSRecursiveLock()

    init(scannerPath: String) { self.scannerPath = scannerPath }

    func run() throws {
        guard FileManager.default.isExecutableFile(atPath: scannerPath) else {
            throw NSError(domain: "M1132USBWatcher", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Scanner service executable not found"])
        }
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in self?.shutdown() }
            source.resume()
            signalSources.append(source)
        }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            throw NSError(domain: "M1132USBWatcher", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Could not create USB notification port"])
        }
        notificationPort = port
        if let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
        }
        let matching = IOUSBHostInterface.__createMatchingDictionary(
            withVendorID: NSNumber(value: usbVendor), productID: NSNumber(value: usbProduct),
            bcdDevice: nil, interfaceNumber: nil, configurationValue: nil,
            interfaceClass: NSNumber(value: usbClass), interfaceSubclass: NSNumber(value: usbClass),
            interfaceProtocol: NSNumber(value: usbClass),
            speed: nil, productIDArray: nil).takeRetainedValue()
        let result = IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, matching,
            usbMatched, Unmanaged.passUnretained(self).toOpaque(), &matchingIterator)
        guard result == KERN_SUCCESS else {
            throw NSError(domain: NSMachErrorDomain, code: Int(result),
                          userInfo: [NSLocalizedDescriptionKey: "Could not watch M1132 USB interface"])
        }
        matched(matchingIterator)
        log("watching HP M1132 USB interface")
        CFRunLoopRun()
    }

    func matched(_ iterator: io_iterator_t) {
        var service = IOIteratorNext(iterator)
        while service != 0 {
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS {
                lock.lock()
                let inserted = matchingServices.insert(id).inserted
                if inserted, let notificationPort {
                    var interest: io_object_t = 0
                    let result = IOServiceAddInterestNotification(notificationPort, service,
                        kIOGeneralInterest, usbInterest, Unmanaged.passUnretained(self).toOpaque(), &interest)
                    if result == KERN_SUCCESS { interestPorts[id] = interest }
                    else { log("USB removal watch failed: \(result)") }
                }
                lock.unlock()
                if inserted {
                    restartAttempts = 0
                    startService()
                }
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
    }

    func interest(_ service: io_service_t, messageType: natural_t) {
        guard messageType == serviceIsTerminated else { return }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS else { return }
        lock.lock()
        matchingServices.remove(id)
        if let interest = interestPorts.removeValue(forKey: id) { IOObjectRelease(interest) }
        let empty = matchingServices.isEmpty
        lock.unlock()
        if empty { stopService() }
    }

    private func startService() {
        lock.lock(); defer { lock.unlock() }
        guard !shuttingDown, !matchingServices.isEmpty, serviceProcess?.isRunning != true else { return }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: scannerPath)
        child.arguments = []
        child.terminationHandler = { [weak self] process in
            guard let self else { return }
            self.lock.lock()
            let wasCurrent = self.serviceProcess === process
            if wasCurrent { self.serviceProcess = nil }
            let retry = wasCurrent && !self.shuttingDown && !self.matchingServices.isEmpty
                && self.restartAttempts < 3
            if retry { self.restartAttempts += 1 }
            let delay = retry ? Double([2, 10, 30][min(self.restartAttempts - 1, 2)]) : 0
            self.lock.unlock()
            log("eSCL service exited with status \(process.terminationStatus)")
            if retry {
                log("retrying eSCL startup in \(Int(delay)) seconds (attempt \(self.restartAttempts)/3)")
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.startService() }
            } else if wasCurrent {
                log("eSCL restart limit reached; restart from diagnostics after resolving the error")
            }
        }
        do {
            try child.run()
            serviceProcess = child
            log("started native eSCL service")
        } catch {
            log("could not start eSCL service: \(error.localizedDescription)")
        }
    }

    private func stopService() {
        lock.lock()
        let child = serviceProcess
        serviceProcess = nil
        lock.unlock()
        guard let child, child.isRunning else { return }
        log("USB scanner disconnected; stopping eSCL service")
        child.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if child.isRunning { kill(child.processIdentifier, SIGKILL) }
        }
    }

    private func shutdown() {
        lock.lock()
        if shuttingDown { lock.unlock(); return }
        shuttingDown = true
        lock.unlock()
        stopService()
        for source in signalSources { source.cancel() }
        CFRunLoopStop(CFRunLoopGetMain())
    }
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: m1132-usb-watcher /path/to/m1132-escl\n".utf8))
    exit(64)
}

do {
    try USBWatcher(scannerPath: CommandLine.arguments[1]).run()
} catch {
    log("watcher failed: \(error.localizedDescription)")
    exit(1)
}
