import Foundation
import IOKit.hid

/// OPD2515 TouchScreen report 1 has five eight-byte finger slots and a
/// three-byte trailer. See Opd2515TouchProto.h in the Pad Mini driver.
package struct PadMiniTap {
    static let vendorID = 0x27c6
    static let productID = 0x9966
    static let productName = "OPD2515 GT9966 TouchScreen"

    package static func matches(vendor: Int, product: Int, name: String) -> Bool {
        vendor == vendorID && product == productID && name == productName
    }

    private var start: (slot: Int, x: Int, y: Int, time: Double)?
    private var rejected = false

    package init() {}

    package mutating func consume(_ report: UnsafeBufferPointer<UInt8>, time: Double) -> Bool {
        guard report.count == 44, report[0] == 1 else {
            start = nil
            rejected = true
            return false
        }
        var contact: Int?
        for slot in stride(from: 1, to: 41, by: 8) where report[slot] & 1 != 0 {
            if contact != nil || report[slot] & 4 == 0 { rejected = true }
            contact = slot
        }
        guard let slot = contact else {
            defer { self = Self() }
            // A normal release keeps Confidence set. A cancellation clears it.
            guard !rejected, let start, report[start.slot] & 4 != 0, report[43] == 0 else { return false }
            return (0..<0.65).contains(time - start.time)
        }
        guard !rejected, report[43] == 1 else { rejected = true; return false }
        let x = Int(report[slot + 2]) | Int(report[slot + 3]) << 8
        let y = Int(report[slot + 4]) | Int(report[slot + 5]) << 8
        if let start {
            let dx = x - start.x, dy = y - start.y
            if slot != start.slot || dx * dx + dy * dy > 64 * 64 { rejected = true }
        } else {
            start = (slot, x, y, time)
        }
        return false
    }
}

/// Opt-in, non-exclusive and limited to this digitizer. Never opens the
/// virtual keyboard, pen or trackpad. Only a completed tap leaves the observer.
final class PadMiniTouchMonitor {
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    private var tracker = PadMiniTap()
    private let tapped: @MainActor () -> Void

    @MainActor init?(tapped: @escaping @MainActor () -> Void) {
        self.tapped = tapped
        let match: [String: Any] = [
            "VendorID": PadMiniTap.vendorID, "ProductID": PadMiniTap.productID,
            "Product": PadMiniTap.productName, "PrimaryUsagePage": 0x0d, "PrimaryUsage": 4
        ]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
        IOHIDManagerRegisterInputReportCallback(manager, { context, result, _, type, id, data, length in
            guard let context, result == kIOReturnSuccess, type == kIOHIDReportTypeInput, id == 1,
                  length >= 0 else { return }
            let monitor = Unmanaged<PadMiniTouchMonitor>.fromOpaque(context).takeUnretainedValue()
            if monitor.tracker.consume(UnsafeBufferPointer(start: data, count: length),
                                       time: ProcessInfo.processInfo.systemUptime) {
                MainActor.assumeIsolated { monitor.tapped() }
            }
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        guard IOHIDManagerOpen(manager, 0) == kIOReturnSuccess else { return nil }
    }

    deinit {
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager, 0)
    }
}
