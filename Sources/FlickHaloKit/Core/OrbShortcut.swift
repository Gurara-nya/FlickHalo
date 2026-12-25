import Foundation

package enum OrbCommand: String, CaseIterable, Codable, Identifiable, Sendable {
    case copy, paste, cut, selectAll, undo, redo
    case returnKey, shiftReturn, tab, space, backspace, forwardDelete, escape
    case keyboard, touchKeyboard, systemKeyboard, draft, snippets, askAI
    case scrollUp, scrollDown, missionControl, screenshot

    package var id: Self { self }

    var title: String {
        switch self {
        case .copy: "复制"
        case .paste: "粘贴"
        case .cut: "剪切"
        case .selectAll: "全选"
        case .undo: "撤销"
        case .redo: "重做"
        case .returnKey: "回车"
        case .shiftReturn: "换行"
        case .tab: "Tab"
        case .space: "空格"
        case .backspace: "退格"
        case .forwardDelete: "前删"
        case .escape: "Esc"
        case .keyboard: "快捷键"
        case .touchKeyboard: "触控键盘"
        case .systemKeyboard: "系统键盘"
        case .draft: "草稿"
        case .snippets: "短语"
        case .askAI: "问 AI"
        case .scrollUp: "上滚"
        case .scrollDown: "下滚"
        case .missionControl: "调度中心"
        case .screenshot: "截图"
        }
    }

    var symbol: String {
        switch self {
        case .copy: "doc.on.doc"
        case .paste: "doc.on.clipboard"
        case .cut: "scissors"
        case .selectAll: "selection.pin.in.out"
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .returnKey: "return"
        case .shiftReturn: "arrow.turn.down.left"
        case .tab: "arrow.right.to.line"
        case .space: "space"
        case .backspace: "delete.left"
        case .forwardDelete: "delete.right"
        case .escape: "escape"
        case .keyboard: "command.square"
        case .touchKeyboard: "keyboard"
        case .systemKeyboard: "accessibility"
        case .draft: "square.and.pencil"
        case .snippets: "bookmark"
        case .askAI: "sparkles"
        case .scrollUp: "chevron.up.2"
        case .scrollDown: "chevron.down.2"
        case .missionControl: "rectangle.3.group"
        case .screenshot: "viewfinder"
        }
    }

    enum Destination {
        case key(MacActionExecutor.TouchKeyAction)
        case panel(PodTab)
        case toggleKeyboard
        case toggleSystemKeyboard
    }

    var destination: Destination {
        switch self {
        case .copy: .key(.copy)
        case .paste: .key(.paste)
        case .cut: .key(.cut)
        case .selectAll: .key(.selectAll)
        case .undo: .key(.undo)
        case .redo: .key(.redo)
        case .returnKey: .key(.returnKey)
        case .shiftReturn: .key(.shiftReturn)
        case .tab: .key(.tab)
        case .space: .key(.space)
        case .backspace: .key(.backspace)
        case .forwardDelete: .key(.forwardDelete)
        case .escape: .key(.escape)
        case .touchKeyboard: .toggleKeyboard
        case .systemKeyboard: .toggleSystemKeyboard
        case .keyboard: .panel(.keystrip)
        case .draft: .panel(.voice)
        case .snippets: .panel(.snippets)
        case .askAI: .panel(.askAI)
        case .scrollUp: .key(.scrollUp)
        case .scrollDown: .key(.scrollDown)
        case .missionControl: .key(.missionControl)
        case .screenshot: .key(.interactiveScreenshot)
        }
    }
}

package enum OrbRing: Int, CaseIterable, Identifiable, Sendable {
    case inner, outer
    package var id: Int { rawValue }
    var title: String { self == .inner ? "内圈" : "外圈" }
    var slots: Range<Int> { (rawValue * 8)..<(rawValue * 8 + 8) }
    static func containing(_ slot: Int) -> Self { slot < 8 ? .inner : .outer }
}

package enum OrbCancelDistance: Int, CaseIterable, Codable, Identifiable, Sendable {
    // Additional travel beyond the last ring's icon centers, before scaling.
    case near = 68, regular = 104, far = 156
    package var id: Int { rawValue }
    var title: String {
        switch self {
        case .near: "较近"
        case .regular: "标准"
        case .far: "较远"
        }
    }
}

package struct OrbApplication: Codable, Hashable, Sendable {
    package let bundleID: String
    package let path: String?
    package let name: String
    package init(bundleID: String, path: String? = nil, name: String) {
        self.bundleID = bundleID
        self.path = path
        self.name = name
    }
}

package struct OrbHotkey: Codable, Hashable, Sendable {
    package var key = "S"
    package var command = true
    package var option = false
    package var control = false
    package var shift = false
    package var name = ""
    package init() {}

    package static let specialKeys = ["Return", "Tab", "Space", "Escape", "Backspace", "ForwardDelete", "Left", "Right", "Up", "Down"]
    package static let keys = specialKeys + "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".map(String.init)
    package var valid: Bool {
        let hasModifier = command || option || control || shift
        return (hasModifier || Self.specialKeys.contains(key)) && Self.keys.contains(key)
    }
    package static func pickerLabel(for key: String) -> String {
        switch key {
        case "Return": "Return (回车 ↩)"
        case "Tab": "Tab (制表 ⇥)"
        case "Space": "Space (空格 ␣)"
        case "Escape": "Escape (Esc ⎋)"
        case "Backspace": "Backspace (退格 ⌫)"
        case "ForwardDelete": "ForwardDelete (前删 ⌦)"
        case "Left": "Left (左 ←)"
        case "Right": "Right (右 →)"
        case "Up": "Up (上 ↑)"
        case "Down": "Down (下 ↓)"
        default: key
        }
    }
    var display: String {
        let symbol = ["Left": "←", "Right": "→", "Up": "↑", "Down": "↓", "Space": "␣",
                      "Tab": "⇥", "Return": "↩", "Escape": "⎋", "Backspace": "⌫",
                      "ForwardDelete": "⌦"][key] ?? key
        return [control ? "⌃" : "", option ? "⌥" : "", shift ? "⇧" : "", command ? "⌘" : "", symbol].joined()
    }
}

package enum OrbShortcut: Codable, Hashable, Sendable {
    case command(OrbCommand)
    case application(OrbApplication)
    case hotkey(OrbHotkey)

    // Clockwise from twelve o'clock. Slot 5 defaults to Return for quick copy -> paste -> send flows.
    package static let defaults: [Self] = [.copy, .cut, .redo, .touchKeyboard, .paste, .returnKey, .undo, .selectAll].map {
        .command($0)
    }
    package static let outerDefaults: [Self] = [
        .command(.scrollUp),
        .application(OrbApplication(bundleID: "com.apple.Notes", name: "备忘录")),
        .application(OrbApplication(bundleID: "com.apple.Safari", name: "Safari")),
        .application(OrbApplication(bundleID: "com.apple.calculator", name: "计算器")),
        .command(.scrollDown), .command(.snippets),
        .application(OrbApplication(bundleID: "com.apple.finder", name: "访达")),
        .command(.askAI)
    ]

    package var title: String {
        switch self {
        case .command(let command): command.title
        case .application(let app): app.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "应用" : app.name
        case .hotkey(let chord): chord.name.isEmpty ? chord.display : chord.name
        }
    }

    var symbol: String {
        switch self {
        case .command(let command): command.symbol
        case .application: "app"
        case .hotkey: "command"
        }
    }
}

package struct OrbWheelConfiguration: Codable, Equatable, Sendable {
    package private(set) var shortcuts: [OrbShortcut]
    package var outerEnabled = true
    package var cancelDistance = OrbCancelDistance.regular
    package var sizing = OrbWheelSizing()
    package var doubleTap = OrbDoubleTap()

    package init(inner: [OrbShortcut] = OrbShortcut.defaults) {
        shortcuts = (inner.count == 8 ? inner : OrbShortcut.defaults) + OrbShortcut.outerDefaults
    }

    // Keep existing assignments when upgrading a saved wheel without tuning.
    package init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        shortcuts = try values.decode([OrbShortcut].self, forKey: .shortcuts)
        guard shortcuts.count == 16 else {
            throw DecodingError.dataCorruptedError(forKey: .shortcuts, in: values, debugDescription: "Expected 16 slots")
        }
        outerEnabled = try values.decode(Bool.self, forKey: .outerEnabled)
        cancelDistance = try values.decode(OrbCancelDistance.self, forKey: .cancelDistance)
        sizing = (try? values.decode(OrbWheelSizing.self, forKey: .sizing)) ?? OrbWheelSizing()
        doubleTap = (try? values.decode(OrbDoubleTap.self, forKey: .doubleTap)) ?? OrbDoubleTap()
        if !OrbDoubleTap.intervalRange.contains(doubleTap.interval) { doubleTap.interval = OrbDoubleTap().interval }
    }

    package var activeSlots: Range<Int> { 0..<(outerEnabled ? 16 : 8) }

    package mutating func assign(_ shortcut: OrbShortcut, at slot: Int) {
        guard shortcuts.indices.contains(slot) else { return }
        // Same-ring built-ins swap as before. Rings are independent, and the
        // same app or user-defined shortcut can be useful in several positions.
        if case .command = shortcut,
           let old = OrbRing.containing(slot).slots.first(where: { shortcuts[$0] == shortcut }) {
            shortcuts.swapAt(slot, old)
        } else {
            shortcuts[slot] = shortcut
        }
    }

    mutating func restore(_ ring: OrbRing) {
        shortcuts.replaceSubrange(ring.slots, with: ring == .inner ? OrbShortcut.defaults : OrbShortcut.outerDefaults)
    }

    static func load(from data: Data?, legacy: Data?) -> Self {
        let decoder = JSONDecoder()
        if let data, let saved = try? decoder.decode(Self.self, from: data), saved.shortcuts.count == 16 {
            return saved
        }
        if let legacy, let old = try? decoder.decode([OrbCommand].self, from: legacy), old.count == 8 {
            return Self(inner: old.map(OrbShortcut.command))
        }
        return Self()
    }
}
