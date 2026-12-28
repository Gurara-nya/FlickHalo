import AppKit
import ApplicationServices
import Carbon.HIToolbox
import IOKit

/// AX objects are immutable handles. Only AXFocusReader performs IPC with them.
struct KeyboardTarget: @unchecked Sendable, Equatable {
    var pid: pid_t
    var window: AXUIElement?
    var field: AXUIElement?
    var localWindow: Int?
    var localEditor: ObjectIdentifier?
    var localDelegate: ObjectIdentifier?
    var fallback = false
    var secure = false
    var systemProtected = false
    var rect: CGRect?

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.pid == rhs.pid && lhs.localWindow == rhs.localWindow &&
              lhs.localEditor == rhs.localEditor && lhs.localDelegate == rhs.localDelegate &&
              lhs.fallback == rhs.fallback else { return false }
        if let lf = lhs.field, let rf = rhs.field {
            return CFEqual(lf, rf)
        }
        return lhs.field == rhs.field && lhs.window == rhs.window
    }

    @MainActor static func local(_ point: CGPoint? = nil, allowSecure: Bool = true) -> Self? {
        guard let win = NSApp.keyWindow, let editor = win.firstResponder as? NSTextView,
              editor.isEditable else { return nil }
        let isSecure = IsSecureEventInputEnabled() ||
            (editor.delegate is NSSecureTextField) || (editor.superview is NSSecureTextField)
        guard allowSecure || !isSecure else { return nil }
        let bounds = win.convertToScreen(editor.convert(editor.visibleRect, to: nil))
        if let point, !bounds.insetBy(dx: -14, dy: -14).contains(point) { return nil }
        let caret = editor.firstRect(forCharacterRange: editor.selectedRange(), actualRange: nil)
        return Self(pid: getpid(), localWindow: win.windowNumber, localEditor: ObjectIdentifier(editor),
                    localDelegate: editor.delegate.map { ObjectIdentifier($0) }, secure: isSecure,
                    rect: caret.height > 0 ? caret : bounds)
    }
}

package enum AXEditableClassifier {
    private static let interactiveRoles: Set<String> = [
        "AXButton", "AXLink", "AXMenuItem", "AXMenuBarItem", "AXCheckBox",
        "AXRadioButton", "AXPopUpButton", "AXTabButton", "AXDisclosureTriangle", "AXToolbar",
        "AXSlider", "AXScrollBar", "AXIncrementor", "AXSplitter", "AXMenu", "AXMenuBar",
        "AXColorWell", "AXSegmentedControl", "AXSwitch", "AXValueIndicator", "AXBusyIndicator",
        "AXProgressIndicator", "AXDockItem", "AXRelevanceIndicator", "AXLevelIndicator",
        "AXRatingIndicator", "AXMenuButton"
    ]
    private static let textRoles: Set<String> = [
        "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"
    ]
    private static let textSubroles: Set<String> = [
        "AXSearchField", "AXTextField", "AXTextArea", "AXComboBox"
    ]
    private static let editableContainerRoles: Set<String> = [
        "AXWebArea", "AXGroup", "AXGenericElement", "AXScrollArea"
    ]
    private static let nonEditableRootRoles: Set<String> = [
        "AXWindow", "AXApplication", "AXSheet", "AXDrawer", "AXGrowArea"
    ]

    package static func isSystemProtectedBundle(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return bundleIdentifier == "com.apple.SecurityAgent" ||
            bundleIdentifier == "com.apple.LocalAuthentication.UIAgent" ||
            bundleIdentifier == "com.apple.CoreServicesUIAgent"
    }

    package static func isInteractiveControl(role: String?) -> Bool {
        guard let role else { return false }
        return interactiveRoles.contains(role)
    }

    package static func isEditable(
        enabled: Bool?,
        secure: Bool,
        role: String?,
        subrole: String?,
        explicitEditable: Bool?,
        readOnly: Bool = false,
        writableValue: Bool,
        writableSelectedText: Bool,
        writableSelectedRange: Bool,
        hasCharacterCount: Bool,
        writableSelectedTextMarkerRange: Bool = false,
        hasInsertionPoint: Bool = false,
        allowSecure: Bool = false
    ) -> Bool {
        guard enabled != false, (allowSecure || !secure), !readOnly, let role else { return false }
        if isInteractiveControl(role: role) || nonEditableRootRoles.contains(role) { return false }
        if secure && allowSecure { return true }
        if let explicitEditable { return explicitEditable }
        if role == "AXSearchField" || subrole == "AXSearchField" || role == "AXComboBox" || subrole == "AXComboBox" {
            return true
        }
        if textRoles.contains(role) || (subrole.map(textSubroles.contains) ?? false) {
            if writableValue || writableSelectedText || writableSelectedRange ||
                writableSelectedTextMarkerRange || hasInsertionPoint {
                return true
            }
            if role == "AXTextArea" || subrole == "AXTextArea" {
                return hasCharacterCount
            }
            return false
        }
        if editableContainerRoles.contains(role) && (writableSelectedText || writableSelectedTextMarkerRange) {
            return true
        }
        return false
    }
}

private extension AXUIElement {
    static let ancestorWalkRoles: Set<String> = [
        "AXStaticText", "AXGroup", "AXWebArea", "AXGenericElement", "AXParagraph",
        "AXHeading", "AXList", "AXListItem", "AXCell", "AXRow", "AXColumn",
        "AXScrollArea", "AXUnknown", "AXTextMarker", "AXLayoutArea", "AXLayoutItem",
        "AXSection", "AXBlockQuote", "AXTable"
    ]
    static let fallbackContainerFocusRoles: Set<String> = [
        "AXWindow", "AXWebArea", "AXGroup", "AXScrollArea", "AXGenericElement", "AXApplication"
    ]

    func read(_ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &result) == .success else { return nil }
        return result
    }
    func related(_ name: String) -> AXUIElement? {
        guard let obj = read(name), CFGetTypeID(obj) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(obj, to: AXUIElement.self)
    }
    func firstWindow() -> AXUIElement? {
        guard let list = read(kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        return list.first
    }
    func writable(_ name: String) -> Bool {
        var ok = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(self, name as CFString, &ok) == .success && ok.boolValue
    }
    var pidValue: pid_t {
        var p: pid_t = 0
        return AXUIElementGetPid(self, &p) == .success ? p : 0
    }
    var roleString: String? { read(kAXRoleAttribute) as? String }
    var isInteractiveControl: Bool { AXEditableClassifier.isInteractiveControl(role: roleString) }
    var secure: Bool {
        let role = roleString
        let subrole = read(kAXSubroleAttribute) as? String
        return role == "AXSecureTextField" || subrole == kAXSecureTextFieldSubrole ||
            subrole == "AXPasswordField" || read("AXProtectedContent") as? Bool == true
    }
    func isEditableElement(allowSecure: Bool) -> Bool {
        let role = roleString
        let subrole = read(kAXSubroleAttribute) as? String
        let enabled = read(kAXEnabledAttribute) as? Bool
        let readOnly = read("AXReadOnly") as? Bool ?? false
        let explicit = read("AXEditable") as? Bool
        if let explicit {
            return AXEditableClassifier.isEditable(
                enabled: enabled, secure: secure, role: role, subrole: subrole,
                explicitEditable: explicit, readOnly: readOnly, writableValue: false,
                writableSelectedText: false, writableSelectedRange: false, hasCharacterCount: false,
                allowSecure: allowSecure
            )
        }
        if secure && allowSecure {
            return AXEditableClassifier.isEditable(
                enabled: enabled, secure: true, role: role, subrole: subrole,
                explicitEditable: nil, readOnly: readOnly, writableValue: false,
                writableSelectedText: false, writableSelectedRange: false, hasCharacterCount: false,
                allowSecure: true
            )
        }
        let isTextRole = role == "AXTextField" || role == "AXTextArea" || role == "AXComboBox" ||
            role == "AXSearchField" || subrole == "AXSearchField" || subrole == "AXTextArea" ||
            subrole == "AXTextField" || subrole == "AXComboBox"
        let isEditableContainer = role == "AXWebArea" || role == "AXGroup" ||
            role == "AXGenericElement" || role == "AXScrollArea"
        guard isTextRole || isEditableContainer else { return false }
        let selTextW = writable(kAXSelectedTextAttribute)
        let selMarkerW = writable("AXSelectedTextMarkerRange")
        if !isTextRole {
            return AXEditableClassifier.isEditable(
                enabled: enabled, secure: secure, role: role, subrole: subrole,
                explicitEditable: nil, readOnly: readOnly, writableValue: false,
                writableSelectedText: selTextW, writableSelectedRange: false, hasCharacterCount: false,
                writableSelectedTextMarkerRange: selMarkerW, allowSecure: allowSecure
            )
        }
        return AXEditableClassifier.isEditable(
            enabled: enabled, secure: secure, role: role, subrole: subrole,
            explicitEditable: nil, readOnly: readOnly,
            writableValue: writable(kAXValueAttribute),
            writableSelectedText: selTextW,
            writableSelectedRange: writable(kAXSelectedTextRangeAttribute),
            hasCharacterCount: read(kAXNumberOfCharactersAttribute) != nil,
            writableSelectedTextMarkerRange: selMarkerW,
            hasInsertionPoint: read(kAXInsertionPointLineNumberAttribute) != nil,
            allowSecure: allowSecure
        )
    }
    func editableSelfOrAncestor(allowSecure: Bool = false) -> AXUIElement? {
        if secure && !allowSecure { return nil }
        if isEditableElement(allowSecure: allowSecure) { return self }
        // WebKit and Chromium expose AXEditableAncestor directly on any element inside
        // an editable input, textarea, or contenteditable editor regardless of nesting depth.
        if let ancestor = related("AXEditableAncestor"), (allowSecure || !ancestor.secure), !ancestor.isInteractiveControl {
            return ancestor
        }
        guard let role = roleString, Self.ancestorWalkRoles.contains(role) else {
            return nil
        }
        var current = related(kAXParentAttribute)
        for _ in 0..<12 {
            guard let node = current else { break }
            if (node.secure && !allowSecure) || node.isInteractiveControl || node.roleString == "AXWindow" || node.roleString == "AXApplication" { break }
            if node.isEditableElement(allowSecure: allowSecure) { return node }
            current = node.related(kAXParentAttribute)
        }
        return nil
    }
    func containsHit(_ hit: AXUIElement, allowSecure: Bool = false) -> Bool {
        var current: AXUIElement? = hit
        for _ in 0..<24 {
            guard let node = current else { break }
            if CFEqual(self, node) { return true }
            if (node.secure && !allowSecure) || node.isInteractiveControl { break }
            current = node.related(kAXParentAttribute)
        }
        return false
    }
    /// Native multiline editors (Notes, TextEdit, Terminal, Mail compose) wrap AXTextArea
    /// inside an AXScrollArea. Tapping whitespace below the last line hits that AXScrollArea.
    func isWrappedByScrollArea(_ hit: AXUIElement) -> Bool {
        guard hit.roleString == "AXScrollArea" else { return false }
        var current = related(kAXParentAttribute)
        for _ in 0..<3 {
            guard let node = current else { break }
            if CFEqual(hit, node) { return true }
            if node.roleString == "AXWindow" || node.roleString == "AXApplication" { break }
            current = node.related(kAXParentAttribute)
        }
        return false
    }
    /// Canvas / virtualized web editors (VS Code Monaco, CodeMirror, Google Docs, xterm.js)
    /// keep focus on a hidden 1x1 or offscreen AXTextArea while rendering visible text in siblings.
    var isHiddenBackingField: Bool {
        guard let rect = frame() else { return true }
        return rect.width <= 8 || rect.height <= 8 || rect.maxX < -500 || rect.maxY < -500
    }
    func sharesEditorContext(with hit: AXUIElement, window: AXUIElement?) -> Bool {
        guard !hit.secure, !hit.isInteractiveControl,
              let hitRole = hit.roleString,
              hitRole != "AXWindow", hitRole != "AXApplication" else { return false }
        if let window, let hitWindow = hit.related(kAXWindowAttribute), !CFEqual(window, hitWindow) {
            return false
        }
        var ancestors = [AXUIElement]()
        var current = related(kAXParentAttribute)
        for _ in 0..<12 {
            guard let node = current else { break }
            let role = node.roleString
            if role == "AXWindow" || role == "AXApplication" { break }
            ancestors.append(node)
            current = node.related(kAXParentAttribute)
        }
        var hitNode: AXUIElement? = hit
        for _ in 0..<16 {
            guard let node = hitNode else { break }
            let role = node.roleString
            if role == "AXWindow" || role == "AXApplication" { break }
            if node.isInteractiveControl { return false }
            if ancestors.contains(where: { CFEqual($0, node) }) { return true }
            hitNode = node.related(kAXParentAttribute)
        }
        return false
    }
    func frame() -> CGRect? {
        var point = CGPoint.zero, size = CGSize.zero
        guard let p = read(kAXPositionAttribute), let s = read(kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
              AXValueGetValue(unsafeDowncast(p, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeDowncast(s, to: AXValue.self), .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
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
        if let box = frame(), box.width > 8, box.height > 8, box.maxX > -500, box.maxY > -500 {
            return box
        }
        return nil
    }
}

actor AXFocusReader {
    enum Result: Sendable { case field(KeyboardTarget), missing(String), blocked }
    private var manualAXPIDs = Set<pid_t>()

    /// Proactively enable AXManualAccessibility when Chromium/Electron apps activate
    /// so their AX tree is already warm before the user taps an input field.
    func prepare(pid: pid_t) {
        guard pid > 0, pid != getpid(), AXIsProcessTrusted() else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        enableManualAXIfNeeded(for: pid, app: app)
    }

    private func enableManualAXIfNeeded(for pid: pid_t, app: AXUIElement) {
        guard !manualAXPIDs.contains(pid) else { return }
        if manualAXPIDs.count > 64 { manualAXPIDs.removeAll() }
        manualAXPIDs.insert(pid)
        // Chromium / Electron apps lazily defer exposing their AX tree until requested.
        _ = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    private func elementAt(_ axClick: CGPoint, app: AXUIElement) -> AXUIElement? {
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(app, Float(axClick.x), Float(axClick.y), &hit) == .success, let hit {
            return hit
        }
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.15)
        if AXUIElementCopyElementAtPosition(systemWide, Float(axClick.x), Float(axClick.y), &hit) == .success, let hit {
            return hit
        }
        return nil
    }

    // AX is synchronous and may block on a hung application. Keep it off the drawing thread.
    func inspect(pid: pid_t, top: CGFloat, click: CGPoint?, manual: Bool,
                 allowSecure: Bool = true, geometry: Bool = true) -> Result {
        guard pid > 0, pid != getpid(), AXIsProcessTrusted() else { return .blocked }
        let systemSecure = IsSecureEventInputEnabled()
        guard allowSecure || !systemSecure else { return .blocked }
        var resolvedPID = pid
        var app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.20)
        enableManualAXIfNeeded(for: pid, app: app)

        var focus = app.related(kAXFocusedUIElementAttribute)
        if focus == nil {
            let systemWide = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(systemWide, 0.15)
            if let sysFocus = systemWide.related(kAXFocusedUIElementAttribute) {
                let focusPID = sysFocus.pidValue
                let isAuxiliaryHelper = focusPID > 0 && focusPID != getpid() &&
                    (focusPID == pid || NSRunningApplication(processIdentifier: focusPID)?.activationPolicy != .regular)
                if isAuxiliaryHelper {
                    resolvedPID = focusPID
                    app = AXUIElementCreateApplication(focusPID)
                    AXUIElementSetMessagingTimeout(app, 0.20)
                    enableManualAXIfNeeded(for: focusPID, app: app)
                    focus = sysFocus
                }
            }
        }

        if let focus {
            let focusPID = focus.pidValue
            if focusPID > 0 && focusPID != getpid() && focusPID != resolvedPID {
                resolvedPID = focusPID
            }
        }
        let bundleID = NSRunningApplication(processIdentifier: resolvedPID)?.bundleIdentifier
            ?? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        let isSystemProtected = AXEditableClassifier.isSystemProtectedBundle(bundleID)

        guard allowSecure || focus?.secure != true else { return .blocked }
        let window = app.related(kAXFocusedWindowAttribute)
            ?? app.related(kAXMainWindowAttribute)
            ?? focus?.related(kAXWindowAttribute)
            ?? app.firstWindow()

        let axClick = click.map { CGPoint(x: $0.x, y: top - $0.y) }
        var cachedHit: AXUIElement?
        var hitFetched = false
        func resolvedHit() -> AXUIElement? {
            if !hitFetched, let axClick {
                hitFetched = true
                cachedHit = elementAt(axClick, app: app)
            }
            return cachedHit
        }

        var editableFocus = focus?.editableSelfOrAncestor(allowSecure: allowSecure)
        var matchedByDirectHit = false
        if editableFocus == nil, let axClick,
           focus == nil || (focus?.roleString.map(AXUIElement.fallbackContainerFocusRoles.contains) ?? false),
           let hit = resolvedHit() {
            if hit.secure && !allowSecure { return .blocked }
            if !hit.isInteractiveControl, let candidate = hit.editableSelfOrAncestor(allowSecure: allowSecure) {
                let hitPID = candidate.pidValue
                let sameOrHelper = hitPID == 0 || hitPID == resolvedPID ||
                    (hitPID != getpid() && NSRunningApplication(processIdentifier: hitPID)?.activationPolicy != .regular)
                let focusedFlag = candidate.read(kAXFocusedAttribute) as? Bool
                if sameOrHelper && focusedFlag != false {
                    if hitPID > 0 && hitPID != resolvedPID { resolvedPID = hitPID }
                    editableFocus = candidate
                    matchedByDirectHit = true
                }
            }
            _ = axClick
        }

        if let editableFocus {
            let resolvedWindow = editableFocus.related(kAXWindowAttribute) ?? window
            var isSecureField = systemSecure || editableFocus.secure
            if let axClick, !matchedByDirectHit {
                if let hit = resolvedHit() {
                    if hit.secure {
                        guard allowSecure else { return .blocked }
                        isSecureField = true
                    }
                    if hit.isInteractiveControl { return .missing("hit-control:\(hit.roleString ?? "nil")") }
                    let directMatch = editableFocus.containsHit(hit, allowSecure: allowSecure)
                    let scrollMatch = editableFocus.isWrappedByScrollArea(hit)
                    let rectMatch = editableFocus.frame()?.insetBy(dx: -24, dy: -24).contains(axClick) ?? false
                    let hiddenMatch = editableFocus.isHiddenBackingField &&
                        editableFocus.sharesEditorContext(with: hit, window: resolvedWindow)
                    guard directMatch || scrollMatch || rectMatch || hiddenMatch else {
                        return .missing("hit-miss:focus=\(editableFocus.roleString ?? "nil"),hit=\(hit.roleString ?? "nil")")
                    }
                } else if let bounds = editableFocus.frame(),
                          bounds.width > 8, bounds.height > 8,
                          !bounds.insetBy(dx: -24, dy: -24).contains(axClick) {
                    return .missing("rect-miss:focus=\(editableFocus.roleString ?? "nil")")
                }
            }
            var target = KeyboardTarget(
                pid: resolvedPID,
                window: resolvedWindow,
                field: editableFocus,
                secure: isSecureField,
                systemProtected: isSystemProtected
            )
            if geometry {
                if let bounds = editableFocus.rectangle() {
                    target.rect = CGRect(x: bounds.minX, y: top - bounds.maxY, width: bounds.width, height: bounds.height)
                } else if let click {
                    target.rect = CGRect(x: click.x - 1, y: click.y - 10, width: 2, height: 20)
                }
            }
            return .field(target)
        }

        guard manual, click == nil else {
            let role = focus?.roleString ?? "nil"
            let subrole = (focus?.read(kAXSubroleAttribute) as? String) ?? "nil"
            return .missing("focus=\(role)/\(subrole)")
        }
        // Manual keystrokes are scoped to the frontmost app even when its AX tree is opaque.
        var target = KeyboardTarget(
            pid: resolvedPID,
            window: window,
            field: focus,
            secure: systemSecure || focus?.secure == true,
            systemProtected: isSystemProtected
        )
        target.fallback = true
        return .field(target)
    }

    func same(_ target: KeyboardTarget, allowSecure: Bool = true) -> Bool {
        if case .field(let now) = inspect(pid: target.pid, top: 0, click: nil,
                                          manual: target.fallback, allowSecure: allowSecure, geometry: false),
           now == target {
            return true
        }
        guard !target.fallback, AXIsProcessTrusted(), (allowSecure || !IsSecureEventInputEnabled()),
              let field = target.field, (allowSecure || !field.secure), field.isEditableElement(allowSecure: allowSecure),
              field.read(kAXFocusedAttribute) as? Bool == true else { return false }
        let fieldPID = field.pidValue
        return fieldPID == 0 || fieldPID == target.pid
    }
}

package struct NativeTouchSnapshot: Equatable {
    package var downs: Int64 = -1
    package var ups: Int64 = -1
    package var reports: Int64 = -1
    package var cancels: Int64 = -1

    /// Once all fingers are up, a new contact must advance Downs, even for
    /// a tap that begins and ends within one polling interval.
    package static func read(after previous: Self? = nil, property: (String) -> Int64) -> Self {
        let downs = property("ErhaiTouchNativeDowns")
        if let previous, downs >= 0, downs == previous.downs, previous.ups == downs {
            return previous
        }
        return Self(downs: downs, ups: property("ErhaiTouchNativeUps"),
                    reports: property("ErhaiTouchNativeReports"), cancels: property("ErhaiTouchNativeCancels"))
    }
}

/// Reads native touch driver counters on demand so focus changes and direct finger taps
/// on display-integrated touchscreens (where AppKit global monitors may receive nothing)
/// are detected without opening any HID input stream.
private final class NativeTouchCounter {
    private var service: io_service_t = 0
    private var lastDowns: Int64 = -1
    private var lastUps: Int64 = -1
    var isAvailable: Bool { service != 0 }

    init() {
        service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("ErhaiTouchHID"))
    }

    deinit {
        if service != 0 { IOObjectRelease(service) }
    }

    private func int64(_ key: String) -> Int64 {
        guard service != 0,
              let ref = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
              let num = ref as? NSNumber else { return -1 }
        return num.int64Value
    }

    func snapshot(after previous: NativeTouchSnapshot? = nil) -> NativeTouchSnapshot {
        NativeTouchSnapshot.read(after: previous, property: int64)
    }

    // The AX and polling paths have independent cursors so neither consumes
    // the other's tap. Only an explicit reset synchronizes both.
    func resetActivity(to snap: NativeTouchSnapshot) {
        lastDowns = snap.downs
        lastUps = snap.ups
    }

    func consumeTouchActivity() -> Bool {
        guard service != 0 else { return false }
        let downs = int64("ErhaiTouchNativeDowns"), ups = int64("ErhaiTouchNativeUps")
        let changed = (downs > lastDowns && lastDowns >= 0) || (ups > lastUps && lastUps >= 0)
        if downs >= 0 { lastDowns = downs }
        if ups >= 0 { lastUps = ups }
        return changed
    }
}

/// Observes the current application's focus, not the user's keystrokes or text.
@MainActor
final class EditableFocusObserver: NSObject {
    private var observer: AXObserver?
    private var global: Any?
    private var local: Any?
    private var eventTap: CFMachPort?
    private var eventTapSource: CFRunLoopSource?
    private var miniMonitor: PadMiniTouchMonitor?
    private var miniTapTask: Task<Void, Never>?
    private var nativeTouchTimer: Timer?
    private var nativeTouchWatcherEnabled = false
    private var watch = NativeTouchSnapshot()
    private var watchDownStartTime: CFTimeInterval = 0
    private var watchDownStartReports: Int64 = 0
    private var watchDownCountAtStart: Int64 = 0
    private var watchDownWasOwn = false
    private var down: CGPoint?
    private var dragging = false
    private var directDownPoint: CGPoint?
    private var directDownNormalized: CGPoint?
    private var directDownTime: CFTimeInterval = 0
    private var directDragging = false
    private var directTapTask: Task<Void, Never>?
    private var lastMouseTapTime: CFTimeInterval = 0
    private var lastMouseEventTime: CFTimeInterval = 0
    private var lastMouseEventKind: UInt32 = 0
    private var lastUserTouchTime: CFTimeInterval = 0
    private var lastOwnPanelTouchTime: CFTimeInterval = 0
    private var lastNonTapTime: CFTimeInterval = 0
    private let nativeTouch = NativeTouchCounter()
    private var pid: pid_t = 0
    var onTap: (CGPoint?) -> Void = { _ in }
    var onNativeTap: () -> Void = {}
    var onDown: () -> Void = {}
    var onFocus: () -> Void = {}
    var onTouchFocus: () -> Void = {}
    var onCaretTap: () -> Void = {}
    var onSwitch: (Bool) -> Void = { _ in }
    var onAppActivated: (pid_t) -> Void = { _ in }
    var onLock: (Bool) -> Void = { _ in }
    var onScreen: () -> Void = {}
    var ownPanel: (NSWindow?) -> Bool = { _ in false }

    func recordOwnTouchActivity() {
        lastOwnPanelTouchTime = CACurrentMediaTime()
        lastUserTouchTime = 0
        watchDownWasOwn = true
        directTapTask?.cancel()
        directTapTask = nil
        if nativeTouchTimer != nil { syncNativeWatchBaseline() }
    }

    func setPadMiniEnabled(_ enabled: Bool) -> Bool {
        guard enabled else {
            miniTapTask?.cancel()
            miniTapTask = nil
            miniMonitor = nil
            return true
        }
        if miniMonitor == nil {
            miniMonitor = PadMiniTouchMonitor { [weak self] in
                guard let self else { return }
                // Prefer the coordinate-bearing AppKit tap when it also arrives.
                self.miniTapTask?.cancel()
                self.miniTapTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(65))
                    guard !Task.isCancelled, let self, self.miniMonitor != nil, self.down == nil else { return }
                    let now = CACurrentMediaTime()
                    guard now - self.lastOwnPanelTouchTime > 0.35, now - self.lastNonTapTime > 0.4,
                          now - self.lastUserTouchTime > 0.15 else { return }
                    self.onNativeTap()
                }
            }
        }
        return miniMonitor != nil
    }

    func setNativeTouchWatcherEnabled(_ enabled: Bool) {
        nativeTouchWatcherEnabled = enabled
        updateNativeTouchWatcher()
    }

    private func syncNativeWatchBaseline() {
        watch = nativeTouch.snapshot()
        nativeTouch.resetActivity(to: watch)
        watchDownStartTime = 0
        watchDownWasOwn = watch.downs > watch.ups
    }

    private func consumeNativeActivity() -> Bool {
        nativeTouchTimer != nil && nativeTouch.consumeTouchActivity()
    }

    private func updateNativeTouchWatcher() {
        let shouldRun = nativeTouchWatcherEnabled && nativeTouch.isAvailable && AXIsProcessTrusted()
        if shouldRun {
            if nativeTouchTimer == nil {
                syncNativeWatchBaseline()
                nativeTouchTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.pollNativeTouchTap() }
                }
            }
        } else {
            nativeTouchTimer?.invalidate()
            nativeTouchTimer = nil
        }
    }

    private func pollNativeTouchTap() {
        let previous = watch
        let snap = nativeTouch.snapshot(after: previous)
        guard snap.downs >= 0, snap.ups >= 0, snap != previous else { return }
        watch = snap
        guard previous.downs >= 0, previous.ups >= 0, snap.downs >= previous.downs, snap.ups >= previous.ups else {
            watchDownStartTime = 0
            watchDownWasOwn = false
            nativeTouch.resetActivity(to: snap)
            return
        }
        let now = CACurrentMediaTime()
        let cancelled = snap.cancels >= 0 && previous.cancels >= 0 && snap.cancels != previous.cancels
        let downDelta = snap.downs - previous.downs
        let upDelta = snap.ups - previous.ups

        if downDelta > 0 && watchDownStartTime == 0 {
            watchDownStartTime = now
            watchDownStartReports = max(0, previous.reports)
            watchDownCountAtStart = previous.downs
            watchDownWasOwn = (now - lastOwnPanelTouchTime) < 0.12
        }

        if cancelled {
            watchDownStartTime = 0
            watchDownWasOwn = false
            markNonTap(now)
            return
        }

        guard upDelta > 0, snap.ups >= snap.downs else { return }
        let duration = watchDownStartTime > 0 ? (now - watchDownStartTime) : 0.1
        let reportDelta = snap.reports >= 0 ? max(0, snap.reports - watchDownStartReports) : 0
        let fingerCount = max(1, snap.downs - watchDownCountAtStart)
        let wasOwn = watchDownWasOwn || (now - lastOwnPanelTouchTime) < 0.25
        watchDownStartTime = 0
        watchDownWasOwn = false

        guard !wasOwn else { return }
        // A short single-finger touch has few HID report frames; reject drags, swipes, and scrolls.
        guard fingerCount == 1, duration < 0.65, reportDelta <= 52 else {
            markNonTap(now)
            return
        }
        // If AppKit/CGEvent already delivered a coordinate-bearing tap, do not double-trigger.
        if down != nil || now - lastMouseTapTime < 0.22 || now - lastMouseEventTime < 0.22 {
            return
        }
        lastUserTouchTime = now
        onNativeTap()
    }

    /// Re-install global event monitors and passive CGEventTap whenever Accessibility trust changes.
    /// Monitors registered before AXIsProcessTrusted() becomes true remain silent on macOS until recreated.
    func refreshGlobalMonitors() {
        if let global {
            NSEvent.removeMonitor(global)
            self.global = nil
        }
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .scrollWheel, .directTouch]
        global = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            self?.handleEvent(event)
        }
        installCGEventTap()
        updateNativeTouchWatcher()
    }

    private func removeCGEventTap() {
        if let source = eventTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            eventTapSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            eventTap = nil
        }
    }

    private func installCGEventTap() {
        removeCGEventTap()
        guard AXIsProcessTrusted() else { return }
        let mask: CGEventMask =
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.scrollWheel.rawValue)
        let ref = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let observer = Unmanaged<EditableFocusObserver>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    MainActor.assumeIsolated { observer.reenableCGEventTap() }
                    return Unmanaged.passUnretained(event)
                }
                let loc = event.location
                MainActor.assumeIsolated { observer.handleCGEvent(type: type, cgLocation: loc) }
                return Unmanaged.passUnretained(event)
            },
            userInfo: ref
        ) else { return }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        eventTap = tap
        eventTapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func reenableCGEventTap() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private func handleCGEvent(type: CGEventType, cgLocation: CGPoint) {
        guard let top = NSScreen.screens.first?.frame.maxY else { return }
        let point = CGPoint(x: cgLocation.x, y: top - cgLocation.y)
        // Ignore events over FlickHalo's own non-activating panels.
        for window in NSApp.windows where window.isVisible && !window.ignoresMouseEvents && window.frame.contains(point) && ownPanel(window) {
            recordOwnTouchActivity()
            return
        }
        let now = CACurrentMediaTime()
        let kind = type.rawValue
        // Deduplicate only the same event type when both CGEventTap and NSEvent monitor receive it.
        if lastMouseEventKind == kind && now - lastMouseEventTime < 0.015 { return }
        lastMouseEventKind = kind
        lastMouseEventTime = now
        switch type {
        case .leftMouseDown:
            down = point
            dragging = false
            lastUserTouchTime = now
            directTapTask?.cancel()
            directTapTask = nil
            onDown()
        case .scrollWheel:
            if down != nil { dragging = true }
            markNonTap(now)
        case .leftMouseDragged:
            if let down, hypot(point.x - down.x, point.y - down.y) > 28 {
                dragging = true
                markNonTap(now)
            }
        case .leftMouseUp:
            defer { down = nil }
            guard let down, !dragging, hypot(point.x - down.x, point.y - down.y) < 32 else {
                markNonTap(now)
                onFocus()
                return
            }
            directTapTask?.cancel()
            directTapTask = nil
            lastMouseTapTime = now
            lastUserTouchTime = now
            onTap(point)
        default: break
        }
    }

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
        center.addObserver(self, selector: #selector(localEditingBegan), name: NSText.didBeginEditingNotification, object: nil)
        for name in [NSWindow.didResignKeyNotification, NSWindow.didBecomeKeyNotification,
                     NSText.didEndEditingNotification] {
            center.addObserver(self, selector: #selector(passiveFocus), name: name, object: nil)
        }
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .scrollWheel, .directTouch]
        local = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            if let self {
                if self.ownPanel(event.window) {
                    self.recordOwnTouchActivity()
                } else if event.window != nil {
                    self.handleEvent(event)
                }
            }
            return event
        }
        refreshGlobalMonitors()
        activated()
    }

    private func screenPoint(for event: NSEvent) -> CGPoint? {
        if let window = event.window {
            return window.convertPoint(toScreen: event.locationInWindow)
        }
        if let global = event.cgEvent?.location, let top = NSScreen.screens.first?.frame.maxY {
            return CGPoint(x: global.x, y: top - global.y)
        }
        return nil
    }

    private func markNonTap(_ now: CFTimeInterval) {
        lastNonTapTime = now
        lastUserTouchTime = 0
        directTapTask?.cancel()
        directTapTask = nil
        _ = consumeNativeActivity()
    }

    private func handleEvent(_ event: NSEvent) {
        if event.type == .directTouch {
            handleDirectTouch(event)
            return
        }
        let point = screenPoint(for: event) ?? event.locationInWindow
        let now = CACurrentMediaTime()
        let kind: UInt32 = switch event.type {
        case .leftMouseDown: CGEventType.leftMouseDown.rawValue
        case .leftMouseUp: CGEventType.leftMouseUp.rawValue
        case .leftMouseDragged: CGEventType.leftMouseDragged.rawValue
        case .scrollWheel: CGEventType.scrollWheel.rawValue
        default: 0
        }
        if kind != 0 && lastMouseEventKind == kind && now - lastMouseEventTime < 0.015 { return }
        if kind != 0 {
            lastMouseEventKind = kind
            lastMouseEventTime = now
        }
        switch event.type {
        case .leftMouseDown:
            down = point
            dragging = false
            lastUserTouchTime = now
            directTapTask?.cancel()
            directTapTask = nil
            onDown()
        case .scrollWheel:
            if down != nil { dragging = true }
            markNonTap(now)
        case .leftMouseDragged:
            if let down, hypot(point.x - down.x, point.y - down.y) > 28 {
                dragging = true
                markNonTap(now)
            }
        case .leftMouseUp:
            defer { down = nil }
            guard let down, !dragging, hypot(point.x - down.x, point.y - down.y) < 32 else {
                markNonTap(now)
                onFocus()
                return
            }
            directTapTask?.cancel()
            directTapTask = nil
            lastMouseTapTime = now
            lastUserTouchTime = now
            onTap(point)
        default: break
        }
    }

    private func handleDirectTouch(_ event: NSEvent) {
        let now = CACurrentMediaTime()
        let touches = event.touches(matching: .any, in: nil).filter { $0.type == .direct }
        guard !touches.isEmpty else { return }
        let began = touches.contains { $0.phase == .began }
        let ended = touches.contains { $0.phase == .ended }
        let cancelled = touches.contains { $0.phase == .cancelled }
        let activeCount = touches.filter { $0.phase == .began || $0.phase == .moved || $0.phase == .stationary }.count

        let firstTouch = touches.first
        let localScreenPoint: CGPoint? = {
            guard let window = event.window, let content = window.contentView, let touch = firstTouch else { return nil }
            let inWindow = content.convert(touch.location(in: content), to: nil)
            return window.convertPoint(toScreen: inWindow)
        }()
        let normalized = firstTouch?.normalizedPosition

        if began && directDownTime == 0 {
            directDownTime = now
            directDownPoint = localScreenPoint
            directDownNormalized = normalized
            directDragging = false
            lastUserTouchTime = now
            onDown()
        } else if activeCount > 1 {
            directDragging = true
            markNonTap(now)
        } else if let start = directDownPoint, let pt = localScreenPoint, hypot(pt.x - start.x, pt.y - start.y) > 32 {
            directDragging = true
            markNonTap(now)
        } else if let start = directDownNormalized, let norm = normalized,
                  hypot(norm.x - start.x, norm.y - start.y) > 0.045 {
            directDragging = true
            markNonTap(now)
        }

        if cancelled {
            directDownTime = 0
            directDownPoint = nil
            directDownNormalized = nil
            directDragging = false
            markNonTap(now)
            return
        }

        if ended && activeCount == 0 {
            let wasTap = directDownTime > 0 && !directDragging && (now - directDownTime) < 0.85
            directDownTime = 0
            directDownPoint = nil
            directDownNormalized = nil
            directDragging = false
            if wasTap {
                if let localScreenPoint {
                    lastUserTouchTime = now
                    onTap(localScreenPoint)
                } else if now - lastMouseTapTime < 0.15 {
                    // Paired leftMouseUp already fired with exact screen coordinates; do not overwrite it with nil.
                    return
                } else if down != nil {
                    // Mouse-down is active and leftMouseUp with exact coordinates is imminent.
                    lastUserTouchTime = now
                    directTapTask?.cancel()
                    directTapTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(65))
                        guard !Task.isCancelled, let self,
                              CACurrentMediaTime() - self.lastMouseTapTime >= 0.15 else { return }
                        self.onTap(nil)
                    }
                } else {
                    lastUserTouchTime = now
                    onTap(nil)
                }
            } else {
                markNonTap(now)
                onFocus()
            }
        }
    }

    private func hadRecentExternalTapActivity() -> Bool {
        let now = CACurrentMediaTime()
        if now - lastOwnPanelTouchTime < 0.35 || now - lastNonTapTime < 0.40 {
            _ = consumeNativeActivity()
            return false
        }
        if consumeNativeActivity() {
            lastUserTouchTime = now
            return true
        }
        return lastUserTouchTime > 0 && (now - lastUserTouchTime) <= 0.70
    }

    @objc private func lock() { onLock(true) }
    @objc private func unlock() { onLock(false) }
    @objc private func screens() { onScreen() }
    @objc private func passiveFocus() { onFocus() }
    @objc private func localEditingBegan() {
        if hadRecentExternalTapActivity() { onTouchFocus() }
        else { onFocus() }
    }

    private func handleAXNotification(_ name: String) {
        if name == kAXFocusedUIElementChangedNotification {
            if hadRecentExternalTapActivity() { onTouchFocus() }
            else { onFocus() }
        } else if name == kAXSelectedTextChangedNotification {
            // Tapping inside an already-focused text field changes/places the caret even when
            // AXFocusedUIElement does not change; only react when paired with an external tap.
            if hadRecentExternalTapActivity() { onCaretTap() }
            else { onFocus() }
        } else {
            // Window focus/miniaturization and UIElementDestroyed notifications must never
            // auto-open a hidden keyboard; only recheck an already visible keyboard.
            onFocus()
        }
    }

    @objc func activated() {
        let current = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        if current != pid {
            let now = CACurrentMediaTime()
            let recentExternalTouch =
                (now - lastOwnPanelTouchTime >= 0.35 && now - lastNonTapTime >= 0.40) &&
                (consumeNativeActivity() || (lastUserTouchTime > 0 && now - lastUserTouchTime <= 0.60))
            if recentExternalTouch {
                lastUserTouchTime = now
            }
            onSwitch(recentExternalTouch)
        }
        pid = current
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            self.observer = nil
        }
        guard current > 0, current != getpid(), AXIsProcessTrusted() else { return }
        onAppActivated(current)
        var token: AXObserver?
        guard AXObserverCreate(current, { _, _, notification, context in
            guard let context else { return }
            let name = notification as String
            MainActor.assumeIsolated {
                Unmanaged<EditableFocusObserver>.fromOpaque(context).takeUnretainedValue().handleAXNotification(name)
            }
        }, &token) == .success, let token else { return }
        observer = token
        let app = AXUIElementCreateApplication(current)
        AXUIElementSetMessagingTimeout(app, 0.15)
        let ref = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXFocusedUIElementChangedNotification, kAXSelectedTextChangedNotification,
                     kAXFocusedWindowChangedNotification, kAXWindowMiniaturizedNotification,
                     kAXUIElementDestroyedNotification] {
            AXObserverAddNotification(token, app, name as CFString, ref)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(token), .commonModes)
    }
}
