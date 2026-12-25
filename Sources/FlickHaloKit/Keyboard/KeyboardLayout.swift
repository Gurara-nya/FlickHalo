import Foundation

package enum KeyFace: Hashable, Sendable {
    case glyph(String), shift, command, space, enter, erase, hide, language, numbers, symbols
    case left, right, undo, redo, paste, tools, microphone, float, mode
    case cancel, candidate(Int, UInt64), expand, separator
    var isLetter: Bool {
        if case .glyph(let letter) = self { return letter.first?.isASCII == true && letter.first?.isLetter == true }
        return false
    }
    var light: Bool {
        switch self { case .glyph, .space: true; default: false }
    }
}

package struct KeyCell: Sendable {
    package var face: KeyFace
    package var rect: CGRect
}

package enum KeyboardLayout {
    package static func panel(in screen: CGRect, floating: Bool, scale: CGFloat, position: CGPoint?,
                              avoiding target: CGRect? = nil) -> CGRect {
        let portrait = screen.height > screen.width
        let maxWidth = max(1, screen.width - 20)
        let maxHeight = max(1, screen.height - 20)
        let height = min(maxHeight, max(258, floating ? 278 * scale :
            min(450 * scale, screen.height * (portrait ? 0.30 : 0.375) * scale)))
        let width = min(maxWidth, floating ? 626 * scale : min(1190 * scale, max(760, height * 2.88)))
        let p = position ?? CGPoint(x: 0.5, y: 0.18)
        var origin = CGPoint(x: screen.minX + 10 + (maxWidth - width) * (floating ? p.x : 0.5),
                             y: screen.minY + 10 + (maxHeight - height) * (floating ? p.y : 0))
        let size = CGSize(width: width, height: height)
        if let target = target?.insetBy(dx: -12, dy: -12), CGRect(origin: origin, size: size).intersects(target) {
            if target.maxY + height <= screen.maxY - 10 { origin.y = target.maxY }
            else if target.minY - height >= screen.minY + 10 { origin.y = target.minY - height }
            else if target.maxX + width < screen.maxX - 10 { origin.x = target.maxX }
            else if target.minX - width > screen.minX + 10 { origin.x = target.minX - width }
        }
        return ScreenBoundsGeometry.clampedFrame(for: size, anchorCenter: CGRect(origin: origin, size: size).center,
                                                 within: screen, margin: 10)
    }

    static func normalized(_ frame: CGRect, in screen: CGRect) -> CGPoint {
        CGPoint(x: max(0, min(1, (frame.minX - screen.minX - 10) / max(1, screen.width - frame.width - 20))),
                y: max(0, min(1, (frame.minY - screen.minY - 10) / max(1, screen.height - frame.height - 20))))
    }

    static func handle(_ size: CGSize) -> CGFloat { min(24, size.height * 0.071) }
    static func toolbar(_ size: CGSize) -> CGFloat { min(56, max(44, size.height * 0.15)) }
    static func top(_ size: CGSize) -> CGFloat { handle(size) + toolbar(size) + 3 }

    package static func keys(size: CGSize, page: Int, chinese: Bool, shifted: Bool) -> [KeyCell] {
        let characters: [[String]]
        switch page {
        case 1:
            characters = ["1234567890", chinese ? "－／：；（）¥@“" : "-/:;()$&@", chinese ? "，。？！、…’" : ".,?!'\"_"].map { $0.map(String.init) }
        case 2:
            characters = ["[]{}#%^*+=", "\\|~<>€£•&", chinese ? "《》「」·—'" : "…—_¥©°•"].map { $0.map(String.init) }
        default:
            characters = ["qwertyuiop","asdfghjkl","zxcvbnm"].map { $0.map { shifted ? $0.uppercased() : String($0) } }
        }
        let shift: KeyFace = page == 0 ? .shift : .symbols
        let marks: [KeyFace] = page == 0 ? [.glyph(chinese ? "，" : ","), .glyph(chinese ? "。" : ".")] : [.glyph(":"), .glyph("\u{60}")]
        let rows: [[KeyFace]] = [
            characters[0].map(KeyFace.glyph) + [.erase],
            characters[1].map(KeyFace.glyph) + [.enter],
            [shift] + characters[2].map(KeyFace.glyph) + marks + [shift],
            [.numbers, .language, .command, .space, .left, .right, .hide]
        ]
        let weights: [[CGFloat]] = [
            Array(repeating: 1, count: 10) + [1.40],
            Array(repeating: 1, count: 9) + [1.90],
            [1.20] + Array(repeating: 1, count: 9) + [1.20],
            [1.42, 1.18, 1.04, 4.28, 1.04, 1.04, 1.40]
        ]
        let margin: CGFloat = size.width > 690 ? 10 : 7
        let unit = (size.width - margin * 2) / 11.4
        let top = top(size)
        let pitch = max(1, (size.height - top - margin) / 4)
        var result = [KeyCell]()
        for (row, keys) in rows.enumerated() {
            var x = margin + (row == 1 ? unit * 0.5 : 0)
            for (key, weight) in zip(keys, weights[row]) {
                let w = weight * unit
                result.append(.init(face: key, rect: CGRect(x: x, y: top + CGFloat(row) * pitch, width: w, height: pitch)))
                x += w
            }
        }
        return result
    }
}

package struct KeyTracking {
    package var started: KeyFace?
    package private(set) var current: KeyFace?
    package private(set) var scrubbed = false
    private var x: CGFloat = 0
    package init() {}
    package mutating func begin(_ face: KeyFace, x: CGFloat) {
        self = Self()
        self.x = x
        started = face
        current = face
    }
    package mutating func move(_ over: KeyFace?) {
        guard let started else { return }
        if started.isLetter { current = over?.isLetter == true ? over : nil }
        else if started == .erase && over != started { cancel() }
        else { current = over == started ? over : nil }
    }
    package mutating func scrub(_ position: CGFloat) -> Int {
        guard started == .space else { return 0 }
        scrubbed = true
        let distance = Int((position - x) / 12)
        x += CGFloat(distance * 12)
        return distance
    }
    package mutating func end() -> KeyFace? {
        defer { cancel() }
        return scrubbed || started == .erase ? nil : current
    }
    package mutating func cancel() { self = Self() }
}

package struct KeyboardModifiers {
    package private(set) var shift = false
    package private(set) var caps = false
    package var command = false
    private var last: TimeInterval?
    package init() {}
    package mutating func toggle(at now: TimeInterval) {
        if caps { shift = false; caps = false; last = nil }
        else if let last, now - last < 0.34 { caps = true; shift = true; self.last = nil }
        else { shift.toggle(); last = now }
    }
    package mutating func consume() { shift = caps; command = false; last = nil }
}
