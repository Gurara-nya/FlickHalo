import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

/// Executes keyboardless touch keystrokes, window tiling, volume/system controls, right-click assistance,
/// and voice-driven Mac actions without stealing app focus.
@MainActor
public enum MacActionExecutor {

    // MARK: - Low-Level CGEvent Keystroke, Scroll & Right-Click Posting

    public nonisolated static func postKeyStroke(keyCode: CGKeyCode, flags: CGEventFlags = []) {
        // Use an isolated private event source and session tap so synthetic modifier
        // flags (especially Command) never mutate global HID modifier state and get stuck.
        guard let source = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        keyDown.flags = flags
        keyUp.flags = []
        keyDown.post(tap: .cgSessionEventTap)
        keyUp.post(tap: .cgSessionEventTap)
    }

    public nonisolated static func postScrollWheel(deltaPixelsY: Int32) {
        guard let source = CGEventSource(stateID: .privateState),
              let scroll = CGEvent(
                scrollWheelEvent2Source: source,
                units: .pixel,
                wheelCount: 1,
                wheel1: deltaPixelsY,
                wheel2: 0,
                wheel3: 0
              ) else {
            return
        }
        scroll.flags = []
        scroll.post(tap: .cgSessionEventTap)
    }

    public nonisolated static func postRightClickAtCurrentCursor() {
        guard let source = CGEventSource(stateID: .privateState),
              let currentPos = CGEvent(source: nil)?.location,
              let rightDown = CGEvent(mouseEventSource: source, mouseType: .rightMouseDown, mouseCursorPosition: currentPos, mouseButton: .right),
              let rightUp = CGEvent(mouseEventSource: source, mouseType: .rightMouseUp, mouseCursorPosition: currentPos, mouseButton: .right) else {
            return
        }
        rightDown.flags = []
        rightUp.flags = []
        rightDown.post(tap: .cgSessionEventTap)
        rightUp.post(tap: .cgSessionEventTap)
    }

    // MARK: - Local Zero-Latency Deterministic Voice Command Matcher

    public nonisolated static func matchLocalVoiceCommand(_ rawUtterance: String) -> VoiceMacAction? {
        let cleaned = rawUtterance
            .lowercased()
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: "。", with: "")
            .replacingOccurrences(of: "，", with: "")
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: ".", with: "")

        guard !cleaned.isEmpty else { return nil }

        switch cleaned {
        case "回车", "发送", "确认", "enter", "return":
            return .sendShortcut(key: "return", modifiers: [])
        case "换行":
            return .sendShortcut(key: "return", modifiers: ["shift"])
        case "退格", "删除", "删掉一个字", "backspace":
            return .sendShortcut(key: "backspace", modifiers: [])
        case "全选", "select all":
            return .sendShortcut(key: "a", modifiers: ["cmd"])
        case "复制", "拷贝", "copy":
            return .sendShortcut(key: "c", modifiers: ["cmd"])
        case "粘贴", "贴上", "paste":
            return .sendShortcut(key: "v", modifiers: ["cmd"])
        case "剪切", "cut":
            return .sendShortcut(key: "x", modifiers: ["cmd"])
        case "撤销", "撤回", "undo":
            return .sendShortcut(key: "z", modifiers: ["cmd"])
        case "重做", "redo":
            return .sendShortcut(key: "z", modifiers: ["cmd", "shift"])
        case "取消", "退出", "esc", "escape":
            return .sendShortcut(key: "escape", modifiers: [])
        case "调度中心", "所有窗口", "mission control":
            return .systemAction(name: "mission_control")
        case "显示桌面", "看桌面", "回到桌面", "show desktop":
            return .systemAction(name: "show_desktop")
        case "截图", "截屏", "区域截图", "screenshot":
            return .systemAction(name: "screenshot_interactive")
        case "关闭窗口", "关闭标签", "关闭标签页", "关掉这个窗口":
            return .systemAction(name: "close_window")
        case "切换应用", "切回上一个应用", "上一个应用", "上一个窗口":
            return .systemAction(name: "switch_prev_app")
        case "往下翻", "向下翻页", "向下滚", "往下滑", "page down":
            return .scrollVertical(deltaY: -360)
        case "往上翻", "向上翻页", "向上滚", "往上滑", "page up":
            return .scrollVertical(deltaY: 360)
        case "左半屏", "放左半屏", "窗口放左边", "窗口左半屏", "靠左分屏":
            return .tileWindow(layout: .leftHalf)
        case "右半屏", "放右半屏", "窗口放右边", "窗口右半屏", "靠右分屏":
            return .tileWindow(layout: .rightHalf)
        case "上半屏", "放上半屏", "窗口上半屏":
            return .tileWindow(layout: .topHalf)
        case "下半屏", "放下半屏", "窗口下半屏":
            return .tileWindow(layout: .bottomHalf)
        case "窗口铺满", "铺满全屏", "最大化", "窗口最大化", "铺满屏幕":
            return .tileWindow(layout: .maximize)
        case "窗口居中", "居中显示", "居中窗口":
            return .tileWindow(layout: .center75)
        case "音量调大", "大点声", "声音大一点", "调高音量", "volume up":
            return .adjustVolume(delta: 15)
        case "音量调小", "小点声", "声音小一点", "调低音量", "volume down":
            return .adjustVolume(delta: -15)
        case "静音", "取消静音", "切换静音", "mute":
            return .adjustVolume(delta: 0)
        default:
            break
        }

        for prefix in ["打开应用", "打开", "启动", "切换到"] {
            if cleaned.hasPrefix(prefix) {
                let target = String(cleaned.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if !target.isEmpty && !target.contains("搜索") && !target.contains("网址") && !target.contains("http") && !target.contains(".com") && target.count <= 18 {
                    return .openApplication(name: target)
                }
            }
        }

        for prefix in ["搜索一下", "网页搜索", "谷歌搜索", "百度搜索", "搜索"] {
            if cleaned.hasPrefix(prefix) {
                let query = String(cleaned.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if !query.isEmpty {
                    return .webSearch(query: query)
                }
            }
        }

        return nil
    }

    // MARK: - Touch Keystrip High-Frequency Actions

    public enum TouchKeyAction: Sendable {
        case combination(String, CGEventFlags)
        case backspace
        case forwardDelete
        case returnKey
        case shiftReturn
        case space
        case tab
        case escape
        case arrowLeft
        case arrowRight
        case arrowUp
        case arrowDown
        case selectLeft
        case selectRight
        case lineStart
        case lineEnd
        case docTop
        case docBottom
        case scrollUp
        case scrollDown
        case undo
        case redo
        case selectAll
        case copy
        case paste
        case cut
        case closeTab
        case newTab
        case zoomIn
        case zoomOut
        case ctrlC
        case ctrlL
        case missionControl
        case interactiveScreenshot
    }

    public static func performTouchKey(_ action: TouchKeyAction, focusMonitor: FocusContextMonitor) async {
        switch action {
        case .missionControl:
            launchMissionControl()
            return
        case .interactiveScreenshot:
            triggerInteractiveScreenshot()
            return
        default:
            break
        }

        focusMonitor.refreshAccessibilityTrust()
        guard focusMonitor.isAccessibilityTrusted else {
            focusMonitor.promptAccessibilityPermission()
            return
        }

        guard await focusMonitor.ensureTargetAppFocused() else { return }

        if case .key(let key, let flags) = stroke(for: action), let code = mapKeyNameToCode(key) {
            postKeyStroke(keyCode: code, flags: flags)
        } else if case .scrollUp = action {
            postScrollWheel(deltaPixelsY: 120)
        } else if case .scrollDown = action {
            postScrollWheel(deltaPixelsY: -120)
        }
    }

    static func stroke(for action: TouchKeyAction) -> Stroke? {
        switch action {
        case .combination(let key, let flags): .key(key, flags)
        case .backspace: .key("backspace")
        case .forwardDelete: .key("forwarddelete")
        case .returnKey: .key("return")
        case .shiftReturn: .key("return", .maskShift)
        case .space: .key("space")
        case .tab: .key("tab")
        case .escape: .key("escape")
        case .arrowLeft: .key("left")
        case .arrowRight: .key("right")
        case .arrowUp: .key("up")
        case .arrowDown: .key("down")
        case .selectLeft: .key("left", .maskShift)
        case .selectRight: .key("right", .maskShift)
        case .lineStart: .key("left", .maskCommand)
        case .lineEnd: .key("right", .maskCommand)
        case .docTop: .key("up", .maskCommand)
        case .docBottom: .key("down", .maskCommand)
        case .undo: .key("z", .maskCommand)
        case .redo: .key("z", [.maskCommand, .maskShift])
        case .selectAll: .key("a", .maskCommand)
        case .copy: .key("c", .maskCommand)
        case .paste: .key("v", .maskCommand)
        case .cut: .key("x", .maskCommand)
        case .closeTab: .key("w", .maskCommand)
        case .newTab: .key("t", .maskCommand)
        case .zoomIn: .key("=", .maskCommand)
        case .zoomOut: .key("-", .maskCommand)
        case .ctrlC: .key("c", .maskControl)
        case .ctrlL: .key("l", .maskControl)
        case .scrollUp, .scrollDown, .missionControl, .interactiveScreenshot: nil
        }
    }

    // MARK: - Accessibility Window Tiling (1-Tap Window Snapping for Touch Displays!)

    @discardableResult
    public static func tileTargetWindow(_ layout: WindowTileLayout, focusMonitor: FocusContextMonitor) async -> Bool {
        focusMonitor.refreshAccessibilityTrust()
        guard focusMonitor.isAccessibilityTrusted else {
            focusMonitor.promptAccessibilityPermission()
            return false
        }
        guard let pid = focusMonitor.targetApp?.pid else { return false }
        guard await focusMonitor.ensureTargetAppFocused() else { return false }

        let appElem = AXUIElementCreateApplication(pid)
        var winRef: CFTypeRef?
        var err = AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute as CFString, &winRef)
        if err != .success || winRef == nil {
            var listRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &listRef) == .success,
               let arr = listRef as? [AXUIElement],
               let first = arr.first {
                winRef = first
                err = .success
            }
        }
        guard err == .success, let winRef, CFGetTypeID(winRef) == AXUIElementGetTypeID() else {
            return false
        }
        let winElem = unsafeDowncast(winRef, to: AXUIElement.self)

        let pointer = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen = targetScreen else { return false }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let axRect = layout.targetAXFrame(forVisibleFrame: screen.visibleFrame, primaryScreenHeight: primaryHeight)

        var origin = axRect.origin
        var size = axRect.size
        guard let posVal = AXValueCreate(.cgPoint, &origin),
              let sizeVal = AXValueCreate(.cgSize, &size) else {
            return false
        }

        // Three-step position -> size -> position ensures reliable resize across screen boundaries
        _ = AXUIElementSetAttributeValue(winElem, kAXPositionAttribute as CFString, posVal)
        _ = AXUIElementSetAttributeValue(winElem, kAXSizeAttribute as CFString, sizeVal)
        _ = AXUIElementSetAttributeValue(winElem, kAXPositionAttribute as CFString, posVal)
        return true
    }

    // MARK: - System Audio Volume Control

    public static func adjustSystemVolume(delta: Int) -> String {
        let script: String
        if delta == 0 {
            script = "set volume output muted (not (output muted of (get volume settings)))"
        } else {
            script = """
            set curVol to output volume of (get volume settings)
            set nextVol to curVol + (\(delta))
            if nextVol > 100 then set nextVol to 100
            if nextVol < 0 then set nextVol to 0
            set volume output muted false
            set volume output volume nextVol
            """
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        try? proc.run()
        if delta == 0 {
            return "已切换系统静音状态"
        }
        return delta > 0 ? "已调高系统音量" : "已调低系统音量"
    }

    // MARK: - Voice-Driven Natural Language Mac Action Execution

    public static func executeVoiceAction(_ action: VoiceMacAction, focusMonitor: FocusContextMonitor) async -> String {
        switch action {
        case .openApplication(let rawName):
            let resolved = resolveAppAlias(rawName)
            if openApplicationByName(resolved) || openApplicationByName(rawName) {
                return "已打开应用：\(resolved)"
            }
            return "未找到应用「\(rawName)」，请检查应用名称。"

        case .openURL(let urlString):
            if let url = URL(string: urlString) {
                NSWorkspace.shared.open(url)
                return "已打开链接：\(urlString)"
            }
            return "无效的网址：\(urlString)"

        case .webSearch(let query):
            let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
            if let url = URL(string: "https://www.google.com/search?q=\(encoded)") {
                NSWorkspace.shared.open(url)
                return "已在浏览器搜索：\(query)"
            }
            return "无法打开搜索链接"

        case .sendShortcut(let key, let modifiers):
            guard let code = mapKeyNameToCode(key) else {
                return "不支持的按键名：\(key)"
            }
            var flags: CGEventFlags = []
            for mod in modifiers {
                switch mod {
                case "cmd", "command": flags.insert(.maskCommand)
                case "shift": flags.insert(.maskShift)
                case "opt", "option", "alt": flags.insert(.maskAlternate)
                case "ctrl", "control": flags.insert(.maskControl)
                default: break
                }
            }
            guard await focusMonitor.ensureTargetAppFocused() else { return "请先选择目标窗口" }
            postKeyStroke(keyCode: code, flags: flags)
            let label = (modifiers + [key]).joined(separator: "+").uppercased()
            return "已发送快捷键：\(label)"

        case .tileWindow(let layout):
            let ok = await tileTargetWindow(layout, focusMonitor: focusMonitor)
            return ok ? "已调整窗口布局：\(layout.title)" : "窗口分屏失败（请确认辅助功能已授权且目标应用有活动窗口）"

        case .adjustVolume(let delta):
            return adjustSystemVolume(delta: delta)

        case .systemAction(let name):
            switch name {
            case "mission_control":
                launchMissionControl()
                return "已呼出调度中心"
            case "show_desktop":
                launchMissionControl(args: ["1"])
                return "已显示桌面"
            case "screenshot_interactive":
                triggerInteractiveScreenshot()
                return "已启动截图，请在屏幕上框选"
            case "close_window":
                await performTouchKey(.closeTab, focusMonitor: focusMonitor)
                return "已关闭当前标签/窗口"
            case "switch_prev_app":
                focusMonitor.switchToPreviousApp()
                return "已切回上一个应用"
            default:
                return "未知系统操作：\(name)"
            }

        case .scrollVertical(let deltaY):
            guard await focusMonitor.ensureTargetAppFocused() else { return "请先选择目标窗口" }
            postScrollWheel(deltaPixelsY: deltaY)
            return deltaY > 0 ? "已向上滚动" : "已向下滚动"

        case .insertText(let text, let pressReturn):
            switch await AdaptiveTextInjector.inject(text: text, appendReturn: pressReturn, focusMonitor: focusMonitor) {
            case .injected: return "已输入文本"
            case .interrupted: return "请重新选择输入框"
            case .copiedToClipboardNeedsAccessibility: return "已复制到剪贴板，请开启辅助功能权限"
            case .emptyText: return "没有可输入的文字"
            }
        }
    }

    // MARK: - System Utilities

    public static func launchMissionControl(args: [String] = []) {
        let url = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = args
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    public static func triggerInteractiveScreenshot() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-c"]
        try? process.run()
    }

    private static func resolveAppAlias(_ name: String) -> String {
        let key = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let map: [String: String] = [
            "终端": "Terminal",
            "命令行": "Terminal",
            "浏览器": "Safari",
            "谷歌浏览器": "Google Chrome",
            "chrome": "Google Chrome",
            "微信": "WeChat",
            "访达": "Finder",
            "文件夹": "Finder",
            "系统设置": "System Settings",
            "设置": "System Settings",
            "备忘录": "Notes",
            "vscode": "Visual Studio Code",
            "vs code": "Visual Studio Code",
            "音乐": "Music",
            "活动监视器": "Activity Monitor"
        ]
        return map[key] ?? name
    }

    private static func openApplicationByName(_ appName: String) -> Bool {
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            $0.localizedName?.caseInsensitiveCompare(appName) == .orderedSame
        }) {
            running.activate()
            return true
        }

        let searchRoots = [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            "\(NSHomeDirectory())/Applications"
        ]
        for root in searchRoots {
            let candidate = URL(fileURLWithPath: root).appendingPathComponent("\(appName).app")
            if FileManager.default.fileExists(atPath: candidate.path) {
                NSWorkspace.shared.openApplication(at: candidate, configuration: NSWorkspace.OpenConfiguration())
                return true
            }
        }
        return false
    }

    static func mapKeyNameToCode(_ key: String) -> CGKeyCode? {
        let table: [String: Int] = [
            ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, ";": kVK_ANSI_Semicolon,
            "'": kVK_ANSI_Quote, "/": kVK_ANSI_Slash, "-": kVK_ANSI_Minus,
            "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket, "=": kVK_ANSI_Equal,
            "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave,
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D,
            "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H,
            "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
            "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P,
            "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
            "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
            "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
            "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7,
            "8": kVK_ANSI_8, "9": kVK_ANSI_9,
            "return": kVK_Return, "enter": kVK_Return,
            "forwarddelete": kVK_ForwardDelete, "backspace": kVK_Delete, "delete": kVK_Delete,
            "escape": kVK_Escape, "esc": kVK_Escape,
            "tab": kVK_Tab, "space": kVK_Space,
            "left": kVK_LeftArrow, "right": kVK_RightArrow,
            "up": kVK_UpArrow, "down": kVK_DownArrow
        ]
        guard let code = table[key.lowercased()] else { return nil }
        return CGKeyCode(code)
    }

    /// Maps every printable US-ASCII character (including uppercase and shifted symbols)
    /// to its hardware virtual keycode + flags for reliable password/terminal direct input.
    package static func mapASCIICharToKey(_ char: Character) -> (CGKeyCode, CGEventFlags)? {
        guard let scalar = char.unicodeScalars.first, char.unicodeScalars.count == 1, scalar.isASCII else { return nil }
        let s = String(char)
        if let lower = s.first, lower.isASCII && lower.isLetter {
            let isUpper = lower.isUppercase
            guard let code = mapKeyNameToCode(s.lowercased()) else { return nil }
            return (code, isUpper ? .maskShift : [])
        }
        if let code = mapKeyNameToCode(s) {
            return (code, [])
        }
        let shifted: [Character: Int] = [
            "!": kVK_ANSI_1, "@": kVK_ANSI_2, "#": kVK_ANSI_3, "$": kVK_ANSI_4, "%": kVK_ANSI_5,
            "^": kVK_ANSI_6, "&": kVK_ANSI_7, "*": kVK_ANSI_8, "(": kVK_ANSI_9, ")": kVK_ANSI_0,
            "_": kVK_ANSI_Minus, "+": kVK_ANSI_Equal, "{": kVK_ANSI_LeftBracket, "}": kVK_ANSI_RightBracket,
            "|": kVK_ANSI_Backslash, ":": kVK_ANSI_Semicolon, "\"": kVK_ANSI_Quote,
            "<": kVK_ANSI_Comma, ">": kVK_ANSI_Period, "?": kVK_ANSI_Slash, "~": kVK_ANSI_Grave
        ]
        if let code = shifted[char] {
            return (CGKeyCode(code), .maskShift)
        }
        if char == " " { return (CGKeyCode(kVK_Space), []) }
        return nil
    }
}
