import Foundation

package enum SymbolCategory: String, CaseIterable, Hashable, Sendable {
    case common = "常用"
    case coding = "编程"
    case math = "数学"
    case marks = "标号"
    case emoji = "表情"
    case controls = "按键"
}

package struct SymbolItem: Hashable, Sendable {
    package var label: String
    package var subtitle: String?
    package var face: KeyFace

    package init(label: String, subtitle: String? = nil, face: KeyFace) {
        self.label = label
        self.subtitle = subtitle
        self.face = face
    }
}

package enum KeyFace: Hashable, Sendable {
    case glyph(String), shift, command, space, enter, erase, hide, language, numbers, symbols
    case left, right, up, down, undo, redo, copy, cut, paste, selectAll
    case tab, escape, forwardDelete, lineStart, lineEnd, shiftEnter
    case tools, microphone, float, mode, systemKeyboard, symbolDrawer, symbolCategory(SymbolCategory)
    case symbolPair(String, String)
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

package enum KeyboardDragOutcome: Equatable, Sendable {
    case stay
    case hide
    case save(CGRect)
}

package enum KeyboardLayout {
    package static func usesSplitLayout(in screen: CGRect, floating: Bool, requested: Bool) -> Bool {
        requested && !floating && screen.width > screen.height && screen.width >= 760
    }

    private static func bankWidth(_ size: CGSize) -> CGFloat {
        min((size.width - 20) * 0.43, max(344, min(440, size.height * 1.1)))
    }

    /// Window coordinates, measured up from the lower edge of the panel.
    static func splitOpening(_ size: CGSize) -> CGRect {
        let inset = 10 + bankWidth(size) + 7
        return CGRect(x: inset, y: 0, width: max(0, size.width - 2 * inset),
                      height: max(0, size.height - top(size) - 5))
    }

    package static func panel(in screen: CGRect, floating: Bool, scale: CGFloat, position: CGPoint?,
                              avoiding target: CGRect? = nil, split: Bool = false) -> CGRect {
        let portrait = screen.height > screen.width
        let maxWidth = max(1, screen.width - 20)
        let maxHeight = max(1, screen.height - 20)
        let height = min(maxHeight, max(258, floating ? 278 * scale :
            min(450 * scale, screen.height * (portrait ? 0.30 : 0.375) * scale)))
        let useSplit = usesSplitLayout(in: screen, floating: floating, requested: split)
        let dockedWidth = useSplit ? 1720 * scale : min(1190 * scale, max(760, height * 2.88))
        let width = min(maxWidth, floating ? 626 * scale : dockedWidth)
        let p = position ?? CGPoint(x: 0.5, y: 0.18)
        var origin = CGPoint(x: screen.minX + 10 + (maxWidth - width) * (floating ? p.x : 0.5),
                             y: screen.minY + 10 + (maxHeight - height) * (floating ? p.y : 0))
        let size = CGSize(width: width, height: height)
        // Respect the user's manually positioned floating keyboard instead of shoving it away.
        // In docked/default placement, avoid compact carets/fields but not giant multiline editors.
        let shouldAvoid = !(floating && position != nil)
        if shouldAvoid, let target, target.height <= screen.height * 0.28 {
            let padded = target.insetBy(dx: -12, dy: -12)
            let inOpening = useSplit && splitOpening(size).insetBy(dx: 12, dy: 12)
                .offsetBy(dx: origin.x, dy: origin.y).contains(padded)
            if !inOpening && CGRect(origin: origin, size: size).intersects(padded) {
                if padded.maxY + height <= screen.maxY - 10 { origin.y = padded.maxY }
                else if padded.minY - height >= screen.minY + 10 { origin.y = padded.minY - height }
                else if padded.maxX + width < screen.maxX - 10 { origin.x = padded.maxX }
                else if padded.minX - width > screen.minX + 10 { origin.x = padded.minX - width }
            }
        }
        return ScreenBoundsGeometry.clampedFrame(for: size, anchorCenter: CGRect(origin: origin, size: size).center,
                                                 within: screen, margin: 10)
    }

    /// Only dismiss via downward handle pull when the keyboard started near the bottom edge
    /// (where it cannot be moved further down) and was pulled cleanly downward without first
    /// dragging upward. Dragging downward from any higher position always moves the keyboard.
    package static func resolveDrag(
        originFrame: CGRect,
        delta: CGPoint,
        maxUpwardDy: CGFloat,
        screen: CGRect
    ) -> KeyboardDragOutcome {
        let raw = originFrame.offsetBy(dx: delta.x, dy: delta.y)
        let safe = ScreenBoundsGeometry.clampedFrame(for: raw.size, anchorCenter: raw.center, within: screen, margin: 10)
        let startedAtBottom = originFrame.minY <= screen.minY + 28
        if startedAtBottom && maxUpwardDy < 24 && delta.y < -88 && -delta.y > abs(delta.x) * 1.65 {
            return .hide
        }
        if hypot(delta.x, delta.y) > 12 {
            return .save(safe)
        }
        return .stay
    }

    package static func floatingDestination(
        from draggedFrame: CGRect,
        rawDeltaX: CGFloat,
        originFrame: CGRect,
        floatingSize: CGSize,
        in screen: CGRect
    ) -> CGRect {
        if abs(originFrame.width - floatingSize.width) < 1 && abs(originFrame.height - floatingSize.height) < 1 {
            return ScreenBoundsGeometry.clampedFrame(
                for: floatingSize, anchorCenter: draggedFrame.center, within: screen, margin: 10
            )
        }
        let minX = screen.minX + 10
        let maxX = max(minX, screen.maxX - 10 - floatingSize.width)
        let targetX = min(max((originFrame.midX + rawDeltaX) - floatingSize.width / 2, minX), maxX)
        let normY = normalized(draggedFrame, in: screen).y
        let minY = screen.minY + 10
        let maxY = max(minY, screen.maxY - 10 - floatingSize.height)
        let targetY = minY + (maxY - minY) * normY
        return CGRect(x: round(targetX), y: round(targetY), width: floatingSize.width, height: floatingSize.height)
    }

    package static func normalized(_ frame: CGRect, in screen: CGRect) -> CGPoint {
        CGPoint(x: max(0, min(1, (frame.minX - screen.minX - 10) / max(1, screen.width - frame.width - 20))),
                y: max(0, min(1, (frame.minY - screen.minY - 10) / max(1, screen.height - frame.height - 20))))
    }

    static func handle(_ size: CGSize) -> CGFloat { min(24, size.height * 0.071) }
    static func toolbar(_ size: CGSize) -> CGFloat { min(56, max(44, size.height * 0.15)) }
    static func top(_ size: CGSize) -> CGFloat { handle(size) + toolbar(size) + 3 }

    package static func flickGlyph(for face: KeyFace, chinese: Bool) -> String? {
        guard case .glyph(let raw) = face else { return nil }
        let key = raw.lowercased()
        let topRow: [String: String] = [
            "q": "1", "w": "2", "e": "3", "r": "4", "t": "5",
            "y": "6", "u": "7", "i": "8", "o": "9", "p": "0"
        ]
        if let digit = topRow[key] { return digit }
        let midRow: [String: String] = chinese ? [
            "a": "@", "s": "#", "d": "¥", "f": "&", "g": "*",
            "h": "（", "j": "）", "k": "“", "l": "”"
        ] : [
            "a": "@", "s": "#", "d": "$", "f": "&", "g": "*",
            "h": "(", "j": ")", "k": "'", "l": "\""
        ]
        if let sym = midRow[key] { return sym }
        let botRow: [String: String] = chinese ? [
            "z": "%", "x": "-", "c": "+", "v": "=", "b": "/",
            "n": "；", "m": "：", "，": "！", ",": "!", "。": "？", ".": "?"
        ] : [
            "z": "%", "x": "-", "c": "+", "v": "=", "b": "/",
            "n": ";", "m": ":", ",": "!", "，": "！", ".": "?", "。": "？"
        ]
        return botRow[key]
    }

    package static func symbolItems(for category: SymbolCategory) -> [SymbolItem] {
        func glyphs(_ values: [String]) -> [SymbolItem] {
            values.map { SymbolItem(label: $0, face: .glyph($0)) }
        }
        switch category {
        case .common:
            return glyphs(["，", "。", "？", "！", "、", "：", "；", "…", "—", "～", "·"]) + [
                SymbolItem(label: "“”", subtitle: "引号", face: .symbolPair("“", "”")),
                SymbolItem(label: "‘’", subtitle: "单引", face: .symbolPair("‘", "’")),
                SymbolItem(label: "（）", subtitle: "括号", face: .symbolPair("（", "）")),
                SymbolItem(label: "【】", subtitle: "方括", face: .symbolPair("【", "】")),
                SymbolItem(label: "《》", subtitle: "书名", face: .symbolPair("《", "》")),
                SymbolItem(label: "「」", subtitle: "直角", face: .symbolPair("「", "」")),
                SymbolItem(label: "()", subtitle: "圆括", face: .symbolPair("(", ")")),
                SymbolItem(label: "[]", subtitle: "中括", face: .symbolPair("[", "]")),
                SymbolItem(label: "{}", subtitle: "花括", face: .symbolPair("{", "}")),
                SymbolItem(label: "\"\"", subtitle: "双引", face: .symbolPair("\"", "\""))
            ] + glyphs(["-", "_", "/", "@", "#", "¥", "$", "%", "&", "*"])
        case .coding:
            return [
                SymbolItem(label: "()", face: .symbolPair("(", ")")),
                SymbolItem(label: "[]", face: .symbolPair("[", "]")),
                SymbolItem(label: "{}", face: .symbolPair("{", "}")),
                SymbolItem(label: "<>", face: .symbolPair("<", ">")),
                SymbolItem(label: "\"\"", face: .symbolPair("\"", "\"")),
                SymbolItem(label: "''", face: .symbolPair("'", "'")),
                SymbolItem(label: "``", face: .symbolPair("`", "`"))
            ] + glyphs([
                "(", ")", "[", "]", "{", "}", "<", ">",
                "/", "\\", "|", "_", "-", "+", "=", "*",
                "&", "^", "%", "$", "#", "@", "!", "?",
                "~", "`", "'", "\"", ";", ":",
                "->", "=>", "!=", "==", "<=", ">=", "&&", "||", "::", "//", "/*", "*/"
            ])
        case .math:
            return glyphs([
                "+", "-", "×", "÷", "=", "≠", "≈", "≤", "≥", "±",
                "∞", "√", "∑", "∏", "∫", "π", "°", "%", "‰",
                "¹", "²", "³", "½", "⅓", "¼", "¾",
                "→", "←", "↑", "↓", "↔", "⇒", "⇔",
                "∈", "∉", "⊂", "⊃", "∪", "∩", "∠", "△", "⊥"
            ])
        case .marks:
            return glyphs([
                "¥", "$", "€", "£", "₩", "℃", "℉",
                "©", "®", "™", "§", "¶", "※", "№",
                "•", "◦", "▪", "★", "☆", "✓", "✗", "✔", "✘",
                "①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧", "⑨", "⑩"
            ])
        case .emoji:
            return glyphs([
                "😀", "😄", "😂", "🥹", "😊", "😍", "😎", "🤔",
                "😅", "😭", "😡", "🤯", "👍", "👎", "👏", "🙏",
                "👌", "🤝", "🔥", "✨", "🎉", "❤️", "💯", "🚀",
                "💡", "⚡", "✅", "❌", "⚠️", "📌", "📎", "📝",
                "💻", "📱", "⌨️", "🎯", "👀", "🙌"
            ])
        case .controls:
            return [
                SymbolItem(label: "Esc", subtitle: "取消", face: .escape),
                SymbolItem(label: "Tab", subtitle: "缩进", face: .tab),
                SymbolItem(label: "⇧⏎", subtitle: "换行", face: .shiftEnter),
                SymbolItem(label: "⌦", subtitle: "前删", face: .forwardDelete),
                SymbolItem(label: "↑", subtitle: "上移", face: .up),
                SymbolItem(label: "↓", subtitle: "下移", face: .down),
                SymbolItem(label: "←", subtitle: "左移", face: .left),
                SymbolItem(label: "→", subtitle: "右移", face: .right),
                SymbolItem(label: "⌘←", subtitle: "行首", face: .lineStart),
                SymbolItem(label: "⌘→", subtitle: "行尾", face: .lineEnd),
                SymbolItem(label: "⌘A", subtitle: "全选", face: .selectAll),
                SymbolItem(label: "⌘C", subtitle: "复制", face: .copy),
                SymbolItem(label: "⌘X", subtitle: "剪切", face: .cut),
                SymbolItem(label: "⌘V", subtitle: "粘贴", face: .paste),
                SymbolItem(label: "⌘Z", subtitle: "撤销", face: .undo),
                SymbolItem(label: "⌘⇧Z", subtitle: "重做", face: .redo),
                SymbolItem(label: "系统键盘", subtitle: "一键切换", face: .systemKeyboard)
            ]
        }
    }

    package static func keys(size: CGSize, page: Int, chinese: Bool, shifted: Bool, split: Bool = false) -> [KeyCell] {
        let characters: [[String]]
        let marks: [KeyFace]
        switch page {
        case 1:
            characters = [
                "1234567890",
                chinese ? "-/：；（）“”@" : "-/:;()$&@",
                chinese ? "，。？！、…～" : ".,?!'\"_"
            ].map { $0.map(String.init) }
            marks = chinese ? [.glyph("‘"), .glyph("’")] : [.glyph("~"), .glyph("`")]
        case 2:
            characters = [
                "[]{}#%^*+=",
                chinese ? "【】《》「」¥·—" : "\\|~<>€£¥°",
                chinese ? "\\|<>_$&" : "…—·±×÷©"
            ].map { $0.map(String.init) }
            marks = chinese ? [.glyph("\""), .glyph("'")] : [.glyph("®"), .glyph("™")]
        default:
            characters = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map { $0.map { shifted ? $0.uppercased() : String($0) } }
            marks = [.glyph(chinese ? "，" : ","), .glyph(chinese ? "。" : ".")]
        }
        let shift: KeyFace = page == 0 ? .shift : .symbols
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
        let top = top(size)
        let pitch = max(1, (size.height - top - margin) / 4)
        var result = [KeyCell]()
        result.reserveCapacity(40)
        if split && size.width >= 740 {
            let half = bankWidth(size)
            // QWERT | YUIOP, ASDFG | HJKL, ZXCVB | NM. Each thumb gets a Space key.
            let cuts = [5, 5, 6, 4]
            for (row, keys) in rows.enumerated() {
                let cut = cuts[row]
                for left in [true, false] {
                    let range = left ? 0..<cut : (row == 3 ? cut - 1 : cut)..<keys.count
                    let widths = range.map { keys[$0] == .space ? 2.14 : weights[row][$0] }
                    let unit = half / widths.reduce(0, +)
                    var x = left ? margin : size.width - margin - half
                    for (index, weight) in zip(range, widths) {
                        let rect = CGRect(x: x, y: top + CGFloat(row) * pitch, width: weight * unit, height: pitch)
                        result.append(.init(face: keys[index], rect: rect))
                        x += rect.width
                    }
                }
            }
            return result
        }
        let unit = (size.width - margin * 2) / 11.4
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
    private var y: CGFloat = 0
    package init() {}
    package mutating func begin(_ face: KeyFace, x: CGFloat, y: CGFloat = 0) {
        self = Self()
        self.x = x
        self.y = y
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
    package mutating func scrub2D(_ point: CGPoint) -> (dx: Int, dy: Int) {
        guard started == .space else { return (0, 0) }
        scrubbed = true
        let dx = Int((point.x - x) / 12)
        let dy = Int((point.y - y) / 22)
        x += CGFloat(dx * 12)
        y += CGFloat(dy * 22)
        return (dx, dy)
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
