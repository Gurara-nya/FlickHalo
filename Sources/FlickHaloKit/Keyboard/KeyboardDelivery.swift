import AppKit
import Carbon.HIToolbox

/// Read the selected layout only for committed Unicode. System pass-through
/// keys, including its own composition, never change the selected input source.
@MainActor
struct KeyboardInputSource {
    var current = { TISCopyCurrentKeyboardInputSource().takeRetainedValue() }
    var ascii = { TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue() }
    var select = { (source: TISInputSource) in TISSelectInputSource(source) == noErr }

    func asciiCapable(_ source: TISInputSource) -> Bool {
        guard let p = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(p).takeUnretainedValue())
    }
}

extension MacActionExecutor {
    @discardableResult
    static func postTargetedKeyCode(_ code: CGKeyCode, flags: CGEventFlags, unicode: String? = nil,
                                    pid: pid_t, allowSecure: Bool = false, viaSession: Bool = false) -> Bool {
        guard AXIsProcessTrusted(), (allowSecure || !IsSecureEventInputEnabled()),
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return false }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let isFocusedHelper = frontPID != pid && NSRunningApplication(processIdentifier: pid)?.activationPolicy != .regular
        guard frontPID == pid || isFocusedHelper else { return false }
        down.flags = flags
        up.flags = []
        if let unicode, !unicode.isEmpty {
            let units = Array(unicode.utf16)
            down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            up.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        // Route secure fields and out-of-process XPC RemoteViews (e.g. System Settings panes,
        // sheets, and NSSecureTextField) through the session event tap so WindowServer delivers
        // to the active keyboard focus instead of dropping host-PID-only Mach events.
        if viaSession || isFocusedHelper {
            down.post(tap: .cgSessionEventTap)
            up.post(tap: .cgSessionEventTap)
        } else {
            down.postToPid(pid)
            up.postToPid(pid)
        }
        return true
    }

    @discardableResult
    static func postTargeted(_ stroke: Stroke, pid: pid_t, allowSecure: Bool = false, viaSession: Bool = false) -> Bool {
        let code: CGKeyCode, flags: CGEventFlags
        switch stroke {
        case .key(let name, let modifiers):
            guard let key = mapKeyNameToCode(name) else { return false }
            code = key
            flags = modifiers
        case .text:
            code = 0
            flags = []
        }
        guard AXIsProcessTrusted(), (allowSecure || !IsSecureEventInputEnabled()),
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return false }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let isFocusedHelper = frontPID != pid && NSRunningApplication(processIdentifier: pid)?.activationPolicy != .regular
        guard frontPID == pid || isFocusedHelper else { return false }
        down.flags = flags
        up.flags = []
        if case .text(let value) = stroke {
            let units = Array(value.utf16)
            down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            up.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        if viaSession || isFocusedHelper {
            down.post(tap: .cgSessionEventTap)
            up.post(tap: .cgSessionEventTap)
        } else {
            down.postToPid(pid)
            up.postToPid(pid)
        }
        return true
    }
}

extension AdaptiveTextInjector {
    /// This path never activates an app and has no automatic replay or copy fallback.
    /// In secure mode, clipboard paste is always disabled, input-source switching is best-effort
    /// (macOS TSM locks TISSelectInputSource during SecureEventInput), and characters are delivered
    /// through the session event tap as real virtual keycodes with Unicode fallback.
    static func sendKeyboard(_ stroke: Stroke, to target: KeyboardTarget, paste: Bool,
                             allowSecure: Bool = true,
                             source: KeyboardInputSource = .init(), validate: () async -> Bool) async -> Bool {
        guard await validate() else { return false }
        let isSecureTarget = target.secure || IsSecureEventInputEnabled()
        guard allowSecure || !isSecureTarget else { return false }
        if target.localEditor != nil {
            guard KeyboardTarget.local(allowSecure: allowSecure) == target,
                  let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return false }
            return edit(editor, stroke)
        }
        guard AXIsProcessTrusted() else { return false }
        guard case .text(let text) = stroke else {
            return MacActionExecutor.postTargeted(
                stroke,
                pid: target.pid,
                allowSecure: allowSecure,
                viaSession: isSecureTarget
            )
        }
        if paste && !isSecureTarget {
            let pb = NSPasteboard.general
            let originalCount = pb.changeCount
            let before = ClipboardSnapshot.capture(from: pb)
            guard await validate(), originalCount == pb.changeCount else { return false }
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
            pb.clearContents()
            guard pb.writeObjects([item]) else { before.restore(to: pb); return false }
            let count = pb.changeCount
            defer { before.restore(to: pb, ifUnchangedSince: count) }
            guard await validate(), count == pb.changeCount,
                  MacActionExecutor.postTargeted(.key("v", .maskCommand), pid: target.pid, allowSecure: false) else { return false }
            try? await Task.sleep(for: .milliseconds(180))
            return true
        }

        // For password / secure fields, never fail when macOS TSM rejects TISSelectInputSource:
        // macOS secure fields already enforce an ASCII layout internally, and we attach both
        // the US-ASCII virtual keycode and the Unicode string on the session event tap.
        if isSecureTarget {
            let previous = source.current()
            var temporary: TISInputSource?
            if !source.asciiCapable(previous) {
                let layout = source.ascii()
                if source.select(layout) {
                    temporary = layout
                    try? await Task.sleep(for: .milliseconds(10))
                }
            }
            defer {
                if let temporary, CFEqual(source.current(), temporary) { _ = source.select(previous) }
            }
            for (index, char) in text.enumerated() {
                if index > 0 { try? await Task.sleep(for: .milliseconds(3)) }
                let str = String(char)
                if let (code, flags) = MacActionExecutor.mapASCIICharToKey(char) {
                    guard MacActionExecutor.postTargetedKeyCode(
                        code,
                        flags: flags,
                        unicode: str,
                        pid: target.pid,
                        allowSecure: allowSecure,
                        viaSession: true
                    ) else {
                        return false
                    }
                } else {
                    guard MacActionExecutor.postTargeted(
                        .text(str),
                        pid: target.pid,
                        allowSecure: allowSecure,
                        viaSession: true
                    ) else {
                        return false
                    }
                }
            }
            if temporary != nil { try? await Task.sleep(for: .milliseconds(24)) }
            return true
        }

        let previous = source.current()
        var temporary: TISInputSource?
        if !source.asciiCapable(previous) {
            let layout = source.ascii()
            guard source.select(layout) else { return false }
            temporary = layout
        }
        defer {
            if let temporary, CFEqual(source.current(), temporary) { _ = source.select(previous) }
        }
        if temporary != nil {
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(10))
                if source.asciiCapable(source.current()) { break }
            }
            guard await validate(), source.asciiCapable(source.current()) else { return false }
        }

        // Keep surrogate pairs intact and respect Quartz's Unicode event limit.
        var pending = text[...]
        repeat {
            let chunk = pending.prefix(10)
            pending = pending.dropFirst(chunk.count)
            guard MacActionExecutor.postTargeted(.text(String(chunk)), pid: target.pid, allowSecure: allowSecure) else { return false }
            if !pending.isEmpty, !(await validate()) { return false }
        } while !pending.isEmpty
        if temporary != nil { try? await Task.sleep(for: .milliseconds(32)) }
        return true
    }

    private static func edit(_ editor: NSTextView, _ stroke: Stroke) -> Bool {
        switch stroke {
        case .text(let value): editor.insertText(value, replacementRange: editor.selectedRange())
        case .key(let key, let flags):
            if flags.contains(.maskCommand) {
                switch key.lowercased() {
                case "a": editor.selectAll(nil)
                case "c": editor.copy(nil)
                case "v": editor.paste(nil)
                case "x": editor.cut(nil)
                case "z": if flags.contains(.maskShift) { editor.undoManager?.redo() } else { editor.undoManager?.undo() }
                case "left": editor.moveToBeginningOfLine(nil)
                case "right": editor.moveToEndOfLine(nil)
                default: return false
                }
            } else {
                switch key {
                case "space": editor.insertText(" ", replacementRange: editor.selectedRange())
                case "backspace": editor.deleteBackward(nil)
                case "return": editor.insertNewline(nil)
                case "forwarddelete": editor.deleteForward(nil)
                case "escape": editor.cancelOperation(nil)
                case "tab": editor.insertTab(nil)
                case "left": if flags.contains(.maskShift) { editor.moveLeftAndModifySelection(nil) } else { editor.moveLeft(nil) }
                case "right": if flags.contains(.maskShift) { editor.moveRightAndModifySelection(nil) } else { editor.moveRight(nil) }
                case "up": editor.moveUp(nil)
                case "down": editor.moveDown(nil)
                default:
                    guard key.count == 1, flags.intersection([.maskControl, .maskAlternate]).isEmpty else { return false }
                    editor.insertText(key, replacementRange: editor.selectedRange())
                }
            }
        }
        return true
    }
}
