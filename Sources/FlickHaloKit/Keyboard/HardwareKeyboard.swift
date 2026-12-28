import Foundation
import IOKit

package struct KeyboardHardware {
    package static func physical(page: Int, usage: Int, builtIn: Bool, transport: String, vendor: Int,
                                 product: Int, name: String, tablet: Bool, coverManaged: Bool = false) -> Bool {
        let lower = name.lowercased()
        guard page == 1, usage == 6, !transport.isEmpty, !transport.lowercased().contains("virtual"),
              !lower.contains("virtual"), !lower.contains("stylus"), !lower.contains("pencil"),
              !lower.contains("mouse"), !lower.contains("digitizer"),
              !(lower.contains("trackpad") && !lower.contains("keyboard")),
              !(vendor == 0x22d9 && product == 0x3869 && (transport == "Serial" || coverManaged)),
              // Logitech M720 and M585/M590 advertise a keyboard for mouse shortcuts.
              !(vendor == 0x046d && (product == 0xb015 || product == 0xb01b)) else { return false }
        if builtIn { return !tablet && transport != "FIFO" && lower.contains("keyboard") }
        return true
    }
}

/// Observe registry changes without opening any HID input stream.
@MainActor
final class HardwareKeyboardMonitor {
    private let port = IONotificationPortCreate(kIOMainPortDefault)
    private var iterators = [io_iterator_t]()
    private var coverNotice: io_object_t = 0
    private var lastState: (connected: Bool, coexist: Bool, padMini: Bool)?
    var changed: (Bool, Bool, Bool) -> Void = { _, _, _ in }

    private static func property(_ device: io_object_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(device, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    func start() {
        guard let port else { return }
        IONotificationPortSetDispatchQueue(port, .main)
        for service in ["IOHIDDevice","ErhaiKeyboard"] {
            for change in [kIOFirstMatchNotification, kIOTerminatedNotification] {
                var iterator: io_iterator_t = 0
                let result = IOServiceAddMatchingNotification(port, change, IOServiceMatching(service), { context, iterator in
                    guard let context else { return }
                    MainActor.assumeIsolated {
                        let monitor = Unmanaged<HardwareKeyboardMonitor>.fromOpaque(context).takeUnretainedValue()
                        monitor.drain(iterator)
                        monitor.refresh()
                    }
                }, Unmanaged.passUnretained(self).toOpaque(), &iterator)
                if result == KERN_SUCCESS {
                    iterators.append(iterator)
                    drain(iterator)
                }
            }
        }
        refresh()
    }

    private func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }

    private func refresh() {
        let cover = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("ErhaiKeyboard"))
        let oskInstalled = FileManager.default.fileExists(atPath: "/Library/LaunchAgents/org.erhai.osk.plist")
            || FileManager.default.fileExists(atPath: "/System/Library/LaunchAgents/org.erhai.osk.plist")
            || FileManager.default.fileExists(atPath: "/usr/local/bin/erhai-osk")
            || FileManager.default.fileExists(atPath: "/opt/erhai/libexec/erhai-osk")
        let systemVirtualKeyboardOn = UserDefaults(suiteName: "com.apple.universalaccess")?.bool(forKey: "virtualKeyboardOnOff") ?? false
        let osk = oskInstalled && systemVirtualKeyboardOn
        var padMini = false
        var connected = false
        var coverManaged = false
        if cover != 0 {
            defer { IOObjectRelease(cover) }
            // Newer drivers also report a detached cover in active BLE use.
            let inUse = Self.property(cover, "erhai-keyboard-in-use") as? Bool
            coverManaged = inUse != nil
            connected = inUse ?? (Self.property(cover, "erhai-keyboard-attached") as? Bool ?? false)
            if coverNotice == 0, let port {
                IOServiceAddInterestNotification(port, cover, kIOGeneralInterest, { context, _, _, _ in
                    guard let context else { return }
                    MainActor.assumeIsolated {
                        Unmanaged<HardwareKeyboardMonitor>.fromOpaque(context).takeUnretainedValue().refresh()
                    }
                }, Unmanaged.passUnretained(self).toOpaque(), &coverNotice)
            }
        } else if coverNotice != 0 {
            IOObjectRelease(coverNotice)
            coverNotice = 0
        }
        var iterator: io_iterator_t = 0
        if !connected, IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &iterator) == KERN_SUCCESS {
            defer { IOObjectRelease(iterator) }
            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }
                func number(_ key: String) -> Int { Self.property(service, key) as? Int ?? 0 }
                func string(_ key: String) -> String { Self.property(service, key) as? String ?? "" }
                let usage = number("PrimaryUsage")
                if usage == 4, number("PrimaryUsagePage") == 0x0d,
                   PadMiniTap.matches(vendor: number("VendorID"), product: number("ProductID"), name: string("Product")) {
                    padMini = true
                }
                guard !connected, usage == 6 else { continue }
                if KeyboardHardware.physical(page: number("PrimaryUsagePage"), usage: 6, builtIn: number("Built-In") != 0,
                    transport: string("Transport"), vendor: number("VendorID"), product: number("ProductID"),
                    name: string("Product"), tablet: cover != 0 || oskInstalled, coverManaged: coverManaged) {
                    connected = true
                    if cover != 0 || padMini { break }
                }
            }
        }
        if let lastState, lastState == (connected, osk, padMini) { return }
        lastState = (connected, osk, padMini)
        changed(connected, osk, padMini)
    }
}
