import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// AX objects are immutable handles. Only AXFocusReader performs IPC with them.
struct KeyboardTarget: @unchecked Sendable, Equatable {
    var pid: pid_t
    var window: AXUIElement?
    var field: AXUIElement?
    var localWindow: Int?
    var localEditor: ObjectIdentifier?
    var localDelegate: ObjectIdentifier?
    var fallback = false
    var rect: CGRect?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pid == rhs.pid && lhs.window == rhs.window && lhs.field == rhs.field &&
        lhs.localWindow == rhs.localWindow && lhs.localEditor == rhs.localEditor &&
        lhs.localDelegate == rhs.localDelegate && lhs.fallback == rhs.fallback
    }

    @MainActor static func local(_ point: CGPoint? = nil) -> Self? {
        guard let win = NSApp.keyWindow, let editor = win.firstResponder as? NSTextView,
              editor.isEditable, !IsSecureEventInputEnabled(),
              !(editor.delegate is NSSecureTextField), !(editor.superview is NSSecureTextField) else { return nil }
        let bounds = win.convertToScreen(editor.convert(editor.visibleRect, to: nil))
        if let point, !bounds.insetBy(dx: -6, dy: -6).contains(point) { return nil }
        let caret = editor.firstRect(forCharacterRange: editor.selectedRange(), actualRange: nil)
        return Self(pid: getpid(), localWindow: win.windowNumber, localEditor: ObjectIdentifier(editor),
                    localDelegate: editor.delegate.map { ObjectIdentifier($0) }, rect: caret.height > 0 ? caret : bounds)
    }
}

private extension AXUIElement {
    func read(_ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &result) == .success else { return nil }
        return result
    }
    func related(_ name: String) -> AXUIElement? {
        guard let obj = read(name), CFGetTypeID(obj) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(obj, to: AXUIElement.self)
    }
    func writable(_ name: String) -> Bool {
        var ok = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(self, name as CFString, &ok) == .success && ok.boolValue
    }
    var secure: Bool {
        let role = read(kAXSubroleAttribute) as? String
        return role == kAXSecureTextFieldSubrole || role == "AXPasswordField" ||
            read("AXProtectedContent") as? Bool == true
    }
    var editable: Bool {
        guard read(kAXEnabledAttribute) as? Bool != false, let role = read(kAXRoleAttribute) as? String,
              !["AXWebArea","AXStaticText","AXButton","AXLink","AXWindow","AXMenuItem"].contains(role)
        else { return false }
        if let explicit = read("AXEditable") as? Bool { return explicit }
        return ["AXTextField","AXTextArea","AXComboBox","AXSearchField"].contains(role) &&
            (writable(kAXValueAttribute) || writable(kAXSelectedTextAttribute))
    }
    func containsHit(_ hit: AXUIElement) -> Bool {
        var current: AXUIElement? = hit
        for _ in 0..<7 {
            guard let node = current else { break }
            if CFEqual(self, node) { return true }
            if node.secure || (node.read(kAXRoleAttribute) as? String) == "AXButton" { break }
            current = node.related(kAXParentAttribute)
        }
        return false
    }
    func rectangle() -> CGRect? {
        var value: CFTypeRef?
        var caret = CGRect.zero
        if let selection = read(kAXSelectedTextRangeAttribute),
           AXUIElementCopyParameterizedAttributeValue(self, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                       selection, &value) == .success,
           let value, CFGetTypeID(value) == AXValueGetTypeID(),
           AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgRect, &caret), caret.height > 0 {
            return caret.insetBy(dx: -2, dy: -2)
        }
        var point = CGPoint.zero, size = CGSize.zero
        guard let p = read(kAXPositionAttribute), let s = read(kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
              AXValueGetValue(unsafeDowncast(p, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeDowncast(s, to: AXValue.self), .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
}

actor AXFocusReader {
    enum Result: Sendable { case field(KeyboardTarget), missing, blocked }

    // AX is synchronous and may block on a hung application. Keep it off the drawing thread.
    func inspect(pid: pid_t, top: CGFloat, click: CGPoint?, manual: Bool, geometry: Bool = true) -> Result {
        guard pid > 0, pid != getpid(), AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return .blocked }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.075)
        guard let window = app.related(kAXFocusedWindowAttribute) else { return .missing }
        let focus = app.related(kAXFocusedUIElementAttribute)
        guard focus?.secure != true else { return .blocked }
        var target = KeyboardTarget(pid: pid, window: window, field: focus)
        if let focus, focus.editable {
            if let owner = focus.related(kAXWindowAttribute), !CFEqual(owner, window) { return .missing }
            if let click {
                var hit: AXUIElement?
                guard AXUIElementCopyElementAtPosition(app, Float(click.x), Float(top - click.y), &hit) == .success,
                      let hit, !hit.secure, focus.containsHit(hit) else { return .missing }
            }
            if geometry, let bounds = focus.rectangle() {
                target.rect = CGRect(x: bounds.minX, y: top - bounds.maxY, width: bounds.width, height: bounds.height)
            }
            return .field(target)
        }
        guard manual, click == nil else { return .missing }
        // Manual keystrokes are limited to the particular opaque front window.
        guard focus?.read(kAXEnabledAttribute) as? Bool != false else { return .blocked }
        target.fallback = true
        return .field(target)
    }

    func same(_ target: KeyboardTarget) -> Bool {
        guard case .field(let now) = inspect(pid: target.pid, top: 0, click: nil,
                                               manual: target.fallback, geometry: false) else { return false }
        return now == target
    }
}

/// Observes the current application's focus, not the user's keystrokes or text.
@MainActor
final class EditableFocusObserver: NSObject {
    private var observer: AXObserver?
    private var global: Any?
    private var local: Any?
    private var down: CGPoint?
    private var dragging = false
    private var pid: pid_t = 0
    var onTap: (CGPoint) -> Void = { _ in }
    var onDown: () -> Void = {}
    var onFocus: () -> Void = {}
    var onSwitch: () -> Void = {}
    var onLock: (Bool) -> Void = { _ in }
    var onScreen: () -> Void = {}
    var ownPanel: (NSWindow?) -> Bool = { _ in false }

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(activated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification] {
            ws.addObserver(self, selector: #selector(lock), name: name, object: nil)
        }
        for name in [NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidWakeNotification] {
            ws.addObserver(self, selector: #selector(unlock), name: name, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(lock), name: .init("com.apple.screenIsLocked"), object: nil)
        distributed.addObserver(self, selector: #selector(unlock), name: .init("com.apple.screenIsUnlocked"), object: nil)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screens), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [NSWindow.didResignKeyNotification, NSWindow.didBecomeKeyNotification,
                     NSText.didEndEditingNotification, NSText.didBeginEditingNotification] {
            center.addObserver(self, selector: #selector(focus), name: name, object: nil)
        }
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .scrollWheel]
        global = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            self?.mouse(event)
        }
        local = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            if let self, !self.ownPanel(event.window), event.window != nil { self.mouse(event) }
            return event
        }
        activated()
    }

    private func mouse(_ event: NSEvent) {
        let point: CGPoint
        if let window = event.window { point = window.convertPoint(toScreen: event.locationInWindow) }
        else if let global = event.cgEvent?.location, let top = NSScreen.screens.first?.frame.maxY {
            point = CGPoint(x: global.x, y: top - global.y)
        } else { point = event.locationInWindow }
        switch event.type {
        case .leftMouseDown:
            down = point
            dragging = false
            onDown()
        case .scrollWheel:
            if down != nil { dragging = true }
        case .leftMouseDragged:
            if let down, hypot(point.x - down.x, point.y - down.y) > 10 { dragging = true }
        case .leftMouseUp:
            defer { down = nil }
            guard let down, !dragging, hypot(point.x - down.x, point.y - down.y) < 12 else { onFocus(); return }
            onTap(point)
        default: break
        }
    }

    @objc private func lock() { onLock(true) }
    @objc private func unlock() { onLock(false) }
    @objc private func screens() { onScreen() }
    @objc private func focus() { onFocus() }
    @objc func activated() {
        let current = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        if current != pid { onSwitch() }
        pid = current
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            self.observer = nil
        }
        guard current > 0, current != getpid(), AXIsProcessTrusted() else { return }
        var token: AXObserver?
        guard AXObserverCreate(current, { _, _, _, context in
            guard let context else { return }
            MainActor.assumeIsolated { Unmanaged<EditableFocusObserver>.fromOpaque(context).takeUnretainedValue().focus() }
        }, &token) == .success, let token else { return }
        observer = token
        let app = AXUIElementCreateApplication(current)
        AXUIElementSetMessagingTimeout(app, 0.05)
        let ref = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification,
                     kAXWindowMiniaturizedNotification, kAXUIElementDestroyedNotification] {
            AXObserverAddNotification(token, app, name as CFString, ref)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(token), .commonModes)
    }
}
