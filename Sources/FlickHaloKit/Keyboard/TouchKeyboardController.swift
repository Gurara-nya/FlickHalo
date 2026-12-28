import AppKit
import OSLog
import Carbon.HIToolbox
import Darwin

/// Direct toggle for macOS's built-in Accessibility Keyboard (AssistiveControl),
/// avoiding a round-trip through System Settings when switching for admin auth dialogs.
enum SystemAccessibilityKeyboard {
    private typealias IsEnabledFn = @convention(c) () -> Bool
    private typealias SetEnabledFn = @convention(c) (Bool) -> Void

    private static let symbols: (isEnabled: IsEnabledFn, setEnabled: SetEnabledFn)? = {
        let paths = [
            "/System/Library/PrivateFrameworks/UniversalAccess.framework/Frameworks/UniversalAccessCore.framework/UniversalAccessCore",
            "/System/Library/PrivateFrameworks/UniversalAccess.framework/UniversalAccess"
        ]
        for path in paths {
            guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { continue }
            if let getSym = dlsym(handle, "UAVirtualKeyboardIsEnabled"),
               let setSym = dlsym(handle, "UAVirtualKeyboardSetEnabled") {
                return (
                    unsafeBitCast(getSym, to: IsEnabledFn.self),
                    unsafeBitCast(setSym, to: SetEnabledFn.self)
                )
            }
        }
        return nil
    }()

    static var isSupported: Bool { symbols != nil }

    static var isEnabled: Bool {
        if let symbols { return symbols.isEnabled() }
        return UserDefaults(suiteName: "com.apple.universalaccess")?.bool(forKey: "virtualKeyboardOnOff") ?? false
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        guard let symbols else { return false }
        symbols.setEnabled(enabled)
        return true
    }
}

@MainActor
public final class TouchKeyboardController {
    private weak var owner: AppCoordinator?
    let preferences = KeyboardPreferences()
    private let observer = EditableFocusObserver()
    private let hardware = HardwareKeyboardMonitor()
    private let reader = AXFocusReader()
    private let session = KeyboardSession()
    private let panel = KeyboardPanel()
    private var view: KeySurface { panel.surface }
    private var gate = KeyboardGate()
    private var target: KeyboardTarget?
    private var suppressedTarget: KeyboardTarget?
    private var lastManualDismissTime: CFTimeInterval = 0
    private var lastRecheckTime: CFTimeInterval = 0
    private var lookup: Task<Void, Never>?
    private var hint: Task<Void, Never>?
    private var caretUpdate: Task<Void, Never>?
    private var locked = false
    private var resolvingTap = false
    private let log = Logger(subsystem: "io.github.gurara-nya.FlickHalo", category: "Keyboard")
    private var lastScreen: NSScreen?
    var active: Bool { gate.visible }

    init(owner: AppCoordinator) {
        self.owner = owner
        view.language = preferences.language
        view.floating = preferences.floating
        view.keyFlicks = preferences.keyFlicks
        preferences.changed = { [weak self] in self?.applyPreferences() }
        session.onChange = { [weak self] in
            guard let self else { return }
            self.view.update(self.session.composition, revision: self.session.revision)
        }
        session.valid = { [weak self] version in await self?.valid(version) ?? false }
        session.deliver = { [weak self] stroke, version in
            guard let self, let target = self.target else { return false }
            let ok = await AdaptiveTextInjector.sendKeyboard(
                stroke,
                to: target,
                paste: self.preferences.paste,
                allowSecure: self.preferences.allowSecureInput
            ) {
                await self.valid(version)
            }
            if ok { self.followCaret(version) }
            return ok
        }
        session.onFailure = { [weak self] reason in
            guard let self else { return }
            self.log.notice("Keyboard delivery failed (reason=\(reason, privacy: .public), pid=\(self.target?.pid ?? 0, privacy: .public), secure=\(self.target?.secure ?? false, privacy: .public), sysSecure=\(IsSecureEventInputEnabled(), privacy: .public))")
            self.tell(reason)
            self.recheck()
        }
        panel.onBounds = { [weak owner] rect in owner?.avoidKeyboard(rect) }
        view.action = { [weak self] in self?.press($0) }
        view.handle = { [weak self] point, phase in self?.drag(point, phase) }
        view.onTouchActivity = { [weak self] in self?.observer.recordOwnTouchActivity() }
    }

    public func start() {
        observer.ownPanel = { [weak self] window in
            guard let self else { return false }
            return window === self.panel.window || (window is NonActivatingPanel && window?.isKeyWindow != true)
        }
        observer.onTap = { [weak self] point in self?.resolve(.click, point) }
        observer.onNativeTap = { [weak self] in self?.handleNativeTap() }
        observer.onDown = { [weak self] in
            guard let self else { return }
            self.lookup?.cancel()
            self.resolvingTap = false
            if self.gate.visible { self.invalidate() }
        }
        observer.onSwitch = { [weak self] touched in
            guard let self else { return }
            self.suppressedTarget = nil
            // If a fresh click/manual lookup is already in flight (e.g. clicking an input in an
            // inactive window triggered this app switch), let it resolve against the newly active app.
            if self.resolvingTap {
                if self.gate.visible, let current = self.target, current.pid != self.front {
                    self.invalidate()
                }
                return
            }
            self.invalidate()
            if self.gate.visible {
                self.recheck()
            } else if touched {
                self.handleTouchFocus()
            }
        }
        observer.onAppActivated = { [weak self] pid in
            guard let self else { return }
            Task { await self.reader.prepare(pid: pid) }
        }
        observer.onFocus = { [weak self] in self?.recheck() }
        observer.onTouchFocus = { [weak self] in self?.handleTouchFocus() }
        observer.onCaretTap = { [weak self] in self?.handleCaretTap() }
        observer.onScreen = { [weak self] in
            self?.view.cancel()
            self?.lastScreen = nil
            self?.arrange()
            self?.recheck()
        }
        observer.onLock = { [weak self] locked in
            self?.locked = locked
            self?.updateNativeWatcher()
            self?.dismiss(safe: true)
        }
        hardware.changed = { [weak self] present, coexist, padMini in
            guard let self else { return }
            self.preferences.connected = present
            self.preferences.coexist = coexist
            self.preferences.padMiniAvailable = padMini
            self.applyPreferences()
        }
        owner?.focusMonitor.onTrustChanged = { [weak self] trusted in
            guard let self else { return }
            if !trusted { self.dismiss(safe: true) }
            self.observer.refreshGlobalMonitors()
            self.observer.activated()
            self.updateNativeWatcher()
        }
        applyPreferences()
        preferences.systemKeyboardActive = SystemAccessibilityKeyboard.isEnabled
        observer.start()
        hardware.start()
        log.notice("Keyboard ready, AX \(AXIsProcessTrusted(), privacy: .public), HID \(self.preferences.connected, privacy: .public)")
        Task {
            do { try await RimePinyin.shared.prepare() }
            catch { self.preferences.notice = "拼音词典未载入，请重新安装完整的轻环应用" }
        }
    }

    private func applyPreferences() {
        let previous = gate.hardware
        gate.automatic = preferences.automatic
        gate.hardware = preferences.respectHardware && preferences.connected
        if (!previous && gate.hardware) || (!preferences.automatic && !gate.visible && resolvingTap) { dismiss() }
        if preferences.language != view.language {
            session.invalidate()
            view.cancel()
            view.page = 0
            view.language = preferences.language
        }
        view.floating = preferences.floating
        view.keyFlicks = preferences.keyFlicks
        view.needsDisplay = true
        updateNativeWatcher()
        arrange()
    }

    private func updateNativeWatcher() {
        let enabled = preferences.automatic && !gate.hardware && !locked
        observer.setNativeTouchWatcherEnabled(enabled)
        let useMini = enabled && preferences.padMiniAvailable && preferences.padMiniEnabled && AXIsProcessTrusted()
        if !observer.setPadMiniEnabled(useMini) {
            preferences.notice = "无法连接 Pad Mini 触摸屏，仍可手动呼出键盘"
        }
    }

    public static func systemKeyboard() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?Keyboard") {
            NSWorkspace.shared.open(url)
        }
    }

    public var isSystemKeyboardEnabled: Bool {
        preferences.systemKeyboardActive
    }

    @discardableResult
    public func refreshSystemKeyboardState() -> Bool {
        let enabled = SystemAccessibilityKeyboard.isEnabled
        if preferences.systemKeyboardActive != enabled {
            preferences.systemKeyboardActive = enabled
        }
        return enabled
    }

    /// Directly toggles macOS's built-in Accessibility Keyboard without jumping to System Settings.
    /// Automatically hides FlickHalo's own touch keyboard when turning the system keyboard ON.
    @discardableResult
    public func toggleSystemKeyboard() -> Bool {
        let next = !SystemAccessibilityKeyboard.isEnabled
        guard SystemAccessibilityKeyboard.setEnabled(next) else {
            Self.systemKeyboard()
            return false
        }
        let actual = SystemAccessibilityKeyboard.isEnabled
        preferences.systemKeyboardActive = actual
        if actual {
            if gate.visible || resolvingTap { dismiss(manual: true) }
            owner?.showToast(.info, "已开启系统辅助键盘")
        } else {
            owner?.showToast(.info, "已关闭系统辅助键盘")
        }
        return actual
    }

    public func toggle() {
        if gate.visible || resolvingTap { dismiss(manual: true) }
        else { resolve(.manual, nil) }
    }

    package var automatic: Bool {
        get { preferences.automatic }
        set { preferences.automatic = newValue }
    }

    func resetLearning() {
        dismiss()
        Task {
            await session.flush()
            do {
                try await RimePinyin.shared.resetLearning()
                preferences.notice = "已清除本机词频"
            } catch { preferences.notice = "无法清除词频，请重试" }
        }
    }

    private func invalidate() {
        caretUpdate?.cancel()
        target = nil
        view.cancel()
        session.invalidate()
    }

    private func dismiss(manual: Bool = false, safe: Bool = false) {
        lookup?.cancel()
        resolvingTap = false
        if manual {
            suppressedTarget = target
            lastManualDismissTime = CACurrentMediaTime()
            observer.recordOwnTouchActivity()
        } else if safe {
            suppressedTarget = nil
        }
        gate.dismiss(manual: manual)
        preferences.visible = false
        view.secureMode = false
        invalidate()
        panel.hide(immediate: safe)
        if safe && (locked || (!preferences.allowSecureInput && IsSecureEventInputEnabled()) || AXIsProcessTrusted()) {
            owner?.cancelRecording()
            owner?.cancelActiveLLMStream()
        }
    }

    private var front: pid_t {
        if NSApp.keyWindow?.isKeyWindow == true && NSApp.keyWindow?.firstResponder is NSTextView { return getpid() }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
    }

    private func recheck() {
        guard !resolvingTap, gate.visible else { return }
        let now = CACurrentMediaTime()
        if target != nil && now - lastRecheckTime < 0.06 { return }
        lastRecheckTime = now
        resolve(.notification, nil)
    }

    private func handleTouchFocus() {
        if gate.visible {
            guard !resolvingTap else { return }
            resolve(.notification, nil)
        } else {
            guard !resolvingTap, CACurrentMediaTime() - lastManualDismissTime >= 0.45 else { return }
            resolve(.focusChange, nil)
        }
    }

    private func handleCaretTap() {
        if gate.visible {
            guard !resolvingTap else { return }
            resolve(.notification, nil)
        } else {
            // Caret placement inside a text field during an external tap proves the user tapped
            // inside the input itself, so reopen even if they previously dismissed the same field.
            guard !resolvingTap, CACurrentMediaTime() - lastManualDismissTime >= 0.45 else { return }
            resolve(.click, nil)
        }
    }

    private func handleNativeTap() {
        guard !resolvingTap, CACurrentMediaTime() - lastManualDismissTime >= 0.45 else { return }
        if gate.visible {
            resolve(.notification, nil)
        } else {
            resolve(.focusChange, nil)
        }
    }

    private func resolve(_ intent: KeyboardGate.Intent, _ point: CGPoint?) {
        guard !locked, let ticket = gate.begin(intent) else { return }
        lookup?.cancel()
        resolvingTap = intent != .notification
        let manual = intent == .manual || (intent == .notification && target?.fallback == true)
        lookup = Task { [weak self] in
            guard let self else { return }
            defer { if ticket == self.gate.revision { self.resolvingTap = false } }
            let start = CACurrentMediaTime()
            let allowSecure = self.preferences.allowSecureInput
            var lastMissingReason = "none"
            for delay in [0, 35, 80, 130, 180] {
                if delay != 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                else { await Task.yield() }
                guard !Task.isCancelled, ticket == self.gate.revision else { return }
                var pid = self.front
                let result: AXFocusReader.Result
                if !allowSecure && IsSecureEventInputEnabled() { result = .blocked }
                else if pid == getpid() {
                    if let local = KeyboardTarget.local(point, allowSecure: allowSecure) {
                        result = .field(local)
                    } else if intent == .manual,
                              let fallbackPID = self.owner?.focusMonitor.targetApp?.pid,
                              fallbackPID != getpid(),
                              let app = NSRunningApplication(processIdentifier: fallbackPID),
                              !app.isTerminated {
                        // When manually triggered from FlickHalo's menu bar or Settings while
                        // no local editor is active, target the previous external application.
                        app.activate()
                        pid = fallbackPID
                        result = await self.reader.inspect(pid: fallbackPID, top: NSScreen.screens.first?.frame.maxY ?? 0,
                                                           click: nil, manual: true, allowSecure: allowSecure)
                    } else {
                        result = .missing("local")
                    }
                } else {
                    result = await self.reader.inspect(pid: pid, top: NSScreen.screens.first?.frame.maxY ?? 0,
                                                       click: point, manual: manual, allowSecure: allowSecure)
                }
                guard !Task.isCancelled, ticket == self.gate.revision else { return }
                let currentFront = self.front
                guard currentFront == pid || (intent == .manual && currentFront == getpid()) else { continue }
                switch result {
                case .blocked:
                    self.log.notice("Keyboard blocked (intent=\(String(describing: intent), privacy: .public), pid=\(pid, privacy: .public), ax=\(AXIsProcessTrusted(), privacy: .public), secure=\(IsSecureEventInputEnabled(), privacy: .public))")
                    if intent == .manual {
                        if !AXIsProcessTrusted() {
                            self.tell("请在「系统设置 → 辅助功能」允许 FlickHalo")
                            self.owner?.onOpenPermissionsRequested?()
                        } else {
                            self.tell("安全输入已开启，请先在键盘设置启用安全直输")
                        }
                    }
                    self.dismiss(safe: true)
                    return
                case .missing(let reason):
                    lastMissingReason = reason
                    if self.target != nil { self.invalidate() }
                case .field(let field):
                    // Never bounce back open on the exact field the user just manually dismissed
                    // unless they explicitly tapped inside it (.click) or triggered it manually.
                    if intent == .focusChange, self.gate.suppressed, let suppressed = self.suppressedTarget, field == suppressed {
                        return
                    }
                    let wasVisible = self.gate.visible
                    let targetChanged = field != self.target || field.secure != self.target?.secure
                    guard self.gate.confirm(ticket, intent) else { return }
                    self.suppressedTarget = nil
                    if field != self.target { self.invalidate() }
                    self.target = field
                    let secureNow = field.secure || IsSecureEventInputEnabled()
                    if self.view.secureMode != secureNow {
                        self.view.secureMode = secureNow
                        if secureNow { self.session.invalidate() }
                        self.view.needsDisplay = true
                    }
                    self.preferences.visible = true
                    self.preferences.notice = ""
                    if field.systemProtected && (!wasVisible || targetChanged) {
                        self.tell("系统授权弹窗受 macOS 保护，请用实体键盘或系统键盘")
                    } else if field.fallback && (!wasVisible || targetChanged) {
                        self.tell("手动模式 · 仅当前窗口")
                    }
                    if !wasVisible || targetChanged {
                        self.log.info("Keyboard shown (intent=\(String(describing: intent), privacy: .public), pid=\(field.pid, privacy: .public), fallback=\(field.fallback, privacy: .public), secure=\(secureNow, privacy: .public))")
                    }
                    self.arrange()
                    return
                }
                if CACurrentMediaTime() - start > 0.62 { break }
            }
            guard !Task.isCancelled, ticket == self.gate.revision else { return }
            self.log.info("Keyboard target missing (intent=\(String(describing: intent), privacy: .public), front=\(self.front, privacy: .public), reason=\(lastMissingReason, privacy: .public))")
            if intent == .focusChange { self.suppressedTarget = nil }
            if intent == .manual { self.tell("请先点按一个可输入的前台窗口") }
            if self.gate.visible { self.dismiss() }
        }
    }

    private func valid(_ version: UInt64) async -> Bool {
        let allowSecure = preferences.allowSecureInput
        guard version == session.generation, gate.visible, !locked,
              (allowSecure || !IsSecureEventInputEnabled()),
              let pinned = target else { return false }
        let frontPID = front
        let isFocusedHelper = frontPID != pinned.pid &&
            pinned.pid != getpid() &&
            NSRunningApplication(processIdentifier: pinned.pid)?.activationPolicy != .regular
        guard frontPID == pinned.pid || isFocusedHelper else { return false }
        if pinned.pid == getpid() { return KeyboardTarget.local(allowSecure: allowSecure) == pinned }
        guard await reader.same(pinned, allowSecure: allowSecure) else { return false }
        let stillFront = front
        return session.generation == version && pinned == target &&
            (stillFront == pinned.pid || isFocusedHelper) && (allowSecure || !IsSecureEventInputEnabled())
    }

    private func followCaret(_ version: UInt64) {
        caretUpdate?.cancel()
        caretUpdate = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(125))
            guard let self, !Task.isCancelled, version == self.session.generation, !self.panel.dragging,
                  !self.preferences.floating, self.view.touch.started == nil else { return }
            self.recheck()
        }
    }

    private func arrange() {
        guard let target, gate.visible, !panel.dragging else { return }
        let point = target.rect?.center ?? NSEvent.mouseLocation
        guard let screen = (preferences.floating ? lastScreen : nil) ??
                NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else { return }
        lastScreen = screen
        let split = KeyboardLayout.usesSplitLayout(in: screen.visibleFrame, floating: preferences.floating,
                                                   requested: preferences.split)
        if view.split != split {
            view.cancel()
            view.split = split
        }
        let frame = KeyboardLayout.panel(in: screen.visibleFrame, floating: preferences.floating,
                                         scale: owner?.settings.touchScaleMode.factor ?? 1,
                                         position: preferences.position(screen), avoiding: target.rect, split: view.split)
        panel.show(frame)
    }

    private func drag(_ point: CGPoint, _ phase: NSEvent.EventType) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? panel.window.screen else { return }
        switch panel.drag(point, phase: phase, screen: screen.visibleFrame) {
        case .none: break
        case .hide: dismiss(manual: true)
        case .save(let frame, let rawDeltaX, let originFrame):
            lastScreen = screen
            let size = KeyboardLayout.panel(in: screen.visibleFrame, floating: true,
                                            scale: owner?.settings.touchScaleMode.factor ?? 1, position: nil).size
            let destination = KeyboardLayout.floatingDestination(
                from: frame,
                rawDeltaX: rawDeltaX,
                originFrame: originFrame,
                floatingSize: size,
                in: screen.visibleFrame
            )
            preferences.save(KeyboardLayout.normalized(destination, in: screen.visibleFrame), on: screen)
            preferences.floating = true
        }
    }

    private func tell(_ message: String) {
        preferences.notice = message
        if gate.visible {
            view.message = message
            view.needsDisplay = true
            hint?.cancel()
            hint = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { self?.view.message = ""; self?.view.needsDisplay = true }
            }
        } else { owner?.showToast(.warning, message) }
    }

    func sendShortcut(_ stroke: Stroke) {
        guard active else { return }
        let input: KeyInput
        switch stroke {
        case .key(let name, let flags) where name.lowercased() == "return":
            input = .modifiedReturn(flags)
        case .key(let name, let flags) where name.lowercased() == "space" && flags.isEmpty:
            input = .space
        case .key(let name, let flags) where name.lowercased() == "backspace" && flags.isEmpty:
            input = .erase
        default:
            input = .direct(stroke)
        }
        let secureNow = target?.secure == true || IsSecureEventInputEnabled()
        session.enqueue(input, language: secureNow ? .english : preferences.language)
    }

    private func press(_ key: KeyFace) {
        let allowSecure = preferences.allowSecureInput
        guard gate.visible, !locked, (allowSecure || !IsSecureEventInputEnabled()) else { dismiss(safe: true); return }
        let secureNow = target?.secure == true || IsSecureEventInputEnabled()
        if view.secureMode != secureNow { view.secureMode = secureNow }
        let language = secureNow ? .english : preferences.language
        var flags: CGEventFlags = []
        if view.command { flags.insert(.maskCommand) }
        if view.shifted { flags.insert(.maskShift) }
        let input: KeyInput
        switch key {
        case .hide: dismiss(manual: true); return
        case .float: preferences.floating.toggle(); return
        case .language:
            if secureNow {
                tell("密码框已启用安全直输（仅英文/符号）")
                return
            }
            preferences.language = preferences.language == .chinese ? .english : .chinese
            return
        case .mode:
            if secureNow {
                toggleSystemKeyboard()
                return
            }
            preferences.language = preferences.language == .chinese ? .english : (preferences.language == .english ? .system : .chinese)
            return
        case .systemKeyboard:
            toggleSystemKeyboard()
            return
        case .shift: view.modifiers.toggle(at: CACurrentMediaTime()); return
        case .command: view.modifiers.command.toggle(); return
        case .numbers:
            if view.symbolDrawer {
                view.symbolDrawer = false
                view.page = 0
            } else {
                view.page = view.page == 0 ? 1 : 0
            }
            return
        case .symbols: view.page = view.page == 1 ? 2 : 1; return
        case .tools:
            view.modifiers.command = false
            if owner?.selectedTab == .keystrip && owner?.visualState == .expandedPod { owner?.collapseToOrb() }
            else { owner?.expandPod(tab: .keystrip) }
            return
        case .microphone:
            view.modifiers.command = false
            guard !secureNow, let owner, target?.localEditor == nil else { return }
            let version = session.generation
            Task {
                guard await valid(version) else { return }
                if owner.visualState == .idleOrb { owner.startOrbDictation() }
                else { owner.toggleRecording(for: owner.draftText.isEmpty ? .dictateNew : .dictateAppend) }
            }
            return
        case .symbolPair(let open, let close):
            view.modifiers.consume()
            session.enqueue(.direct(.text(open + close)), language: language)
            session.enqueue(.direct(.key("left")), language: language)
            return
        case .glyph(let value): input = view.command ? .direct(.key(value, flags)) : .glyph(value)
        case .cancel: input = .cancel
        case .candidate(let index, let revision): input = .pick(index, revision)
        case .space: input = view.command ? .direct(.key("space", flags)) : .space
        case .erase: input = view.command ? .direct(.key("backspace", flags)) : .erase
        case .enter: input = .modifiedReturn(flags)
        case .shiftEnter: input = .modifiedReturn(.maskShift)
        case .left, .right: input = .direct(.key(key == .left ? "left" : "right", flags))
        case .up, .down: input = .direct(.key(key == .up ? "up" : "down", flags))
        case .tab: input = .direct(.key("tab", flags))
        case .escape: input = .direct(.key("escape", flags))
        case .forwardDelete: input = .direct(.key("forwarddelete", flags))
        case .lineStart: input = .direct(.key("left", .maskCommand))
        case .lineEnd: input = .direct(.key("right", .maskCommand))
        case .selectAll: input = .direct(.key("a", .maskCommand))
        case .copy: input = .direct(.key("c", .maskCommand))
        case .cut: input = .direct(.key("x", .maskCommand))
        case .paste: input = .direct(.key("v", .maskCommand))
        case .undo: input = .direct(.key("z", .maskCommand))
        case .redo: input = .direct(.key("z", [.maskCommand, .maskShift]))
        case .separator, .expand, .symbolDrawer, .symbolCategory: return
        }
        view.modifiers.consume()
        session.enqueue(input, language: language)
    }
}
