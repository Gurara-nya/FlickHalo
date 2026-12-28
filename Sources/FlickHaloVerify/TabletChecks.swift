import CoreGraphics
import Foundation
import FlickHaloKit

func tabletChecks() -> [(Bool, String)] {
    var results = [(Bool, String)]()
    func expect(_ ok: Bool, _ name: String) { results.append((ok, name)) }

    let wide = CGRect(x: -1504, y: 24, width: 1504, height: 920)
    let portrait = CGRect(x: 0, y: 0, width: 920, height: 1504)
    func split(_ screen: CGRect, _ floating: Bool = false, _ requested: Bool = true) -> Bool {
        KeyboardLayout.usesSplitLayout(in: screen, floating: floating, requested: requested)
    }
    expect(split(wide) && !split(wide, false, false) && !split(wide, true) && !split(portrait) &&
           !split(CGRect(x: 0, y: 0, width: 640, height: 480)),
           "Split mode is opt-in and falls back on rotation, narrow displays and floating panels")
    let panel = KeyboardLayout.panel(in: wide, floating: false, scale: 1, position: nil, split: true)
    expect(wide.contains(panel) && panel.minX <= wide.minX + 18 && panel.maxX >= wide.maxX - 18,
           "Split keys can reach both edges on a tablet with a negative screen origin")
    func avoiding(_ x: CGFloat) -> CGRect {
        KeyboardLayout.panel(in: wide, floating: false, scale: 1, position: nil,
                             avoiding: CGRect(x: x, y: panel.midY, width: 2, height: 22), split: true)
    }
    expect(avoiding(wide.midX) == panel && avoiding(panel.minX + 75).minY > panel.midY,
           "The keyboard avoids a caret behind keys but stays still for a caret in the opening")
    var facesOK = true, sizesOK = true, gapOK = true
    for width: CGFloat in [740, 834, 1024, 1190, 1484, 1700] {
        for page in 0...2 {
            for chinese in [true, false] {
                for shifted in [true, false] {
                    let size = CGSize(width: width, height: 278)
                    let normal = KeyboardLayout.keys(size: size, page: page, chinese: chinese, shifted: shifted)
                    let cells = KeyboardLayout.keys(size: size, page: page, chinese: chinese, shifted: shifted, split: true)
                    let spaces = cells.filter { $0.face == .space }
                    facesOK = facesOK && cells.filter { $0.face != .space }.map(\.face) ==
                        normal.filter { $0.face != .space }.map(\.face) && spaces.count == 2 &&
                        spaces[0].rect.midX < width / 2 && spaces[1].rect.midX > width / 2
                    for (index, cell) in cells.enumerated() {
                        let rect = cell.rect
                        sizesOK = sizesOK && CGRect(origin: .zero, size: size).contains(rect) &&
                            rect.width >= 44 && rect.height >= 44 &&
                            !cells.prefix(index).contains { $0.rect.insetBy(dx: 0.01, dy: 0.01).intersects(rect) }
                        gapOK = gapOK && (rect.maxX <= width / 2 - 40 || rect.minX >= width / 2 + 40)
                    }
                }
            }
        }
    }
    expect(facesOK, "Split keyboard keeps every letter, symbol and control with one Space per thumb")
    expect(sizesOK, "Split hit regions stay inside the panel, disjoint and at least 44 pt")
    expect(gapOK, "No hidden key in the central gap on any split page")

    var values: [String: Int64] = ["ErhaiTouchNativeDowns": 5, "ErhaiTouchNativeUps": 5,
                                   "ErhaiTouchNativeReports": 70, "ErhaiTouchNativeCancels": 1]
    var reads = 0
    func read(_ key: String) -> Int64 {
        reads += 1
        return values[key] ?? -1
    }
    let start = NativeTouchSnapshot.read(property: read)
    reads = 0
    let idle = NativeTouchSnapshot.read(after: start, property: read)
    expect(idle == start && reads == 1, "An idle native touch poll needs just one driver property")
    values["ErhaiTouchNativeDowns"] = 6
    values["ErhaiTouchNativeReports"] = 73
    let down = NativeTouchSnapshot.read(after: idle, property: read)
    values["ErhaiTouchNativeUps"] = 6
    values["ErhaiTouchNativeReports"] = 84
    values["ErhaiTouchNativeCancels"] = 2
    let up = NativeTouchSnapshot.read(after: down, property: read)
    expect(down.downs == 6 && down.ups == 5 && up.ups == 6 && up.reports == 84 && up.cancels == 2,
           "A held finger still observes lift and cancellation with an unchanged down count")
    values["ErhaiTouchNativeDowns"] = 7
    values["ErhaiTouchNativeUps"] = 7
    let fast = NativeTouchSnapshot.read(after: up, property: read)
    expect(fast.downs == 7 && fast.ups == 7, "A complete tap between polls is preserved")
    values.removeValue(forKey: "ErhaiTouchNativeDowns")
    let missing = NativeTouchSnapshot.read(after: fast, property: read)
    expect(missing.downs == -1 && missing.ups == 7, "Missing driver counters never masquerade as a fresh tap")
    func bluetooth(_ name: String, _ vendor: Int, _ product: Int, managed: Bool = false) -> Bool {
        KeyboardHardware.physical(page: 1, usage: 6, builtIn: false, transport: "Bluetooth Low Energy",
                                  vendor: vendor, product: product, name: name, tablet: true, coverManaged: managed)
    }
    expect(!bluetooth("M585/M590", 0x046d, 0xb01b) && bluetooth("Keyboard", 0x1234, 0xb01b) &&
           bluetooth("Keyboard with Trackpad", 0x046d, 0x1234),
           "Logitech M585/M590 shortcut collection does not silence a touch keyboard or blacklist real keyboards")
    expect(!bluetooth("KA030", 0x22d9, 0x3869, managed: true) && bluetooth("KA030", 0x22d9, 0x3869),
           "A detached BLE cover only defers to Erhai when the driver reports its usage state")
    var gate = KeyboardGate()
    if let ticket = gate.begin(.click) {
        gate.automatic = false
        expect(!gate.confirm(ticket, .click) && !gate.visible, "Turning off auto-open rejects a pending automatic lookup")
    } else { expect(false, "Auto-open must start enabled") }
    gate.automatic = true
    if let ticket = gate.begin(.focusChange) {
        gate.hardware = true
        expect(!gate.confirm(ticket, .focusChange), "Keyboard attachment rejects a pending focus reply")
    } else { expect(false, "Focus lookup starts without hardware") }
    gate.automatic = false
    if let ticket = gate.begin(.manual) {
        expect(gate.confirm(ticket, .manual), "Menu and orb still open the keyboard when both suppressions apply")
    } else { expect(false, "Manual request must remain available") }
    expect(PadMiniTap.matches(vendor: 0x27c6, product: 0x9966, name: "OPD2515 GT9966 TouchScreen") &&
           !PadMiniTap.matches(vendor: 0x27c6, product: 0x9968, name: "OPD2515 GT9966 VirtualTrackpad") &&
           !PadMiniTap.matches(vendor: 0x27c6, product: 0x9966, name: "Other device"),
           "Pad Mini fallback is limited to the integrated GT9966 touchscreen")
    func report(_ x: Int, _ flags: UInt8, second: Bool = false) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 44)
        bytes[0] = 1
        bytes[17] = flags
        bytes[18] = 2
        bytes[19] = UInt8(x & 255)
        bytes[20] = UInt8(x >> 8)
        bytes[21] = 130
        bytes[43] = flags & 1
        if second { bytes[1] = 7; bytes[43] += 1 }
        return bytes
    }
    func taps(_ events: [[UInt8]], step: Double = 0.05) -> Int {
        var tracker = PadMiniTap()
        var count = 0
        for (i, bytes) in events.enumerated() {
            if bytes.withUnsafeBufferPointer({ tracker.consume($0, time: Double(i) * step) }) { count += 1 }
        }
        return count
    }
    let startTap = report(254, 7), release = report(256, 4)
    expect(taps([startTap, report(256, 7), release, release]) == 1,
           "A Pad Mini finger tap in a nonzero slot fires once on lift")
    expect(taps([startTap, report(256, 0)]) == 0 && taps([startTap, release], step: 1) == 0 &&
           taps([startTap, report(345, 7), release]) == 0 && taps([startTap, report(255, 7, second: true), startTap, release]) == 0,
           "Cancel, long press, scroll and a second finger cannot reopen the Pad Mini keyboard")
    var foreign = startTap
    foreign[0] = 2
    expect(taps([foreign, release]) == 0 && taps([startTap, [1, 7], release]) == 0,
           "Malformed or unrelated HID reports are discarded safely")
    return results
}
