import AppKit
import OSLog
import Carbon.HIToolbox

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
    private var lookup: Task<Void, Never>?
    private var hint: Task<Void, Never>?
    private var caretUpdate: Task<Void, Never>?
    private var locked = false
    private var resolvingTap = false
    private var lastScreen: NSScreen?
    var active: Bool { gate.visible }

    init(owner: AppCoordinator) {
        self.owner = owner
        view.language = preferences.language
        view.floating = preferences.floating
        preferences.changed = { [weak self] in self?.applyPreferences() }
        session.onChange = { [weak self] in
            guard let self else { return }
            self.view.update(self.session.composition, revision: self.session.revision)
        }
        session.valid = { [weak self] version in await self?.valid(version) ?? false }
        session.deliver = { [weak self] stroke, version in
            guard let self, let target = self.target else { return false }
            let ok = await AdaptiveTextInjector.sendKeyboard(stroke, to: target, paste: self.preferences.paste) {
                await self.valid(version)
            }
            if ok { self.followCaret(version) }
            return ok
        }
        session.onFailure = { [weak self] reason in
            self?.tell(reason)
            self?.recheck()
        }
        panel.onBounds = { [weak owner] rect in owner?.avoidKeyboard(rect) }
        view.action = { [weak self] in self?.press($0) }
        view.handle = { [weak self] point, phase in self?.drag(point, phase) }
    }

    public func start() {
        observer.ownPanel = { [weak self] window in
            guard let self else { return false }
            return window === self.panel.window || (window is NonActivatingPanel && window?.isKeyWindow != true)
        }
        observer.onTap = { [weak self] point in self?.resolve(.click, point) }
        observer.onDown = { [weak self] in
            guard let self else { return }
            self.lookup?.cancel()
            self.resolvingTap = false
            if self.gate.visible { self.invalidate() }
        }
        observer.onSwitch = { [weak self] in
            guard let self else { return }
            self.invalidate()
            self.resolvingTap = false
            self.recheck()
        }
        observer.onFocus = { [weak self] in self?.recheck() }
        observer.onScreen = { [weak self] in
            self?.lastScreen = nil
            self?.arrange()
            self?.recheck()
        }
        observer.onLock = { [weak self] locked in
            self?.locked = locked
            self?.dismiss(safe: true)
        }
        hardware.changed = { [weak self] present, coexist in
            guard let self else { return }
            self.preferences.connected = present
            self.preferences.coexist = coexist
            self.applyPreferences()
        }
        owner?.focusMonitor.onTrustChanged = { [weak self] trusted in
            if !trusted { self?.dismiss(safe: true) }
            self?.observer.activated()
        }
        applyPreferences()
        observer.start()
        hardware.start()
        let log = Logger(subsystem: "io.github.gurara-nya.FlickHalo", category: "Keyboard")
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
        view.needsDisplay = true
        arrange()
    }

    public static func systemKeyboard() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?Keyboard") {
            NSWorkspace.shared.open(url)
        }
    }

    public func toggle() {
        if gate.visible || resolvingTap { dismiss(manual: true) }
        else { resolve(.manual, nil) }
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
        gate.dismiss(manual: manual)
        preferences.visible = false
        invalidate()
        panel.hide(immediate: safe)
        if safe && (locked || IsSecureEventInputEnabled() || AXIsProcessTrusted()) {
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
        resolve(.notification, nil)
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
            for delay in [0, 32, 76] {
                if delay != 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                else { await Task.yield() }
                guard !Task.isCancelled, ticket == self.gate.revision else { return }
                let pid = self.front
                let result: AXFocusReader.Result
                if IsSecureEventInputEnabled() { result = .blocked }
                else if pid == getpid() {
                    result = KeyboardTarget.local(point).map(AXFocusReader.Result.field) ?? .missing
                } else {
                    result = await self.reader.inspect(pid: pid, top: NSScreen.screens.first?.frame.maxY ?? 0,
                                                       click: point, manual: manual)
                }
                guard !Task.isCancelled, ticket == self.gate.revision else { return }
                guard self.front == pid else { continue }
                switch result {
                case .blocked:
                    if intent == .manual {
                        if !AXIsProcessTrusted() { self.owner?.onOpenPermissionsRequested?() }
                        else { self.tell("安全输入已开启，请使用系统键盘") }
                    }
                    self.dismiss(safe: true)
                    return
                case .missing:
                    if self.target != nil { self.invalidate() }
                case .field(let field):
                    guard self.gate.confirm(ticket, intent) else { return }
                    if field != self.target { self.invalidate() }
                    self.target = field
                    self.preferences.visible = true
                    self.preferences.notice = ""
                    if field.fallback { self.tell("手动模式 · 仅当前窗口") }
                    self.arrange()
                    return
                }
                if CACurrentMediaTime() - start > 0.14 { break }
            }
            guard !Task.isCancelled, ticket == self.gate.revision else { return }
            if intent == .manual { self.tell("请先点按一个可输入的前台窗口") }
            self.dismiss()
        }
    }

    private func valid(_ version: UInt64) async -> Bool {
        guard version == session.generation, gate.visible, !locked, !IsSecureEventInputEnabled(),
              let pinned = target, front == pinned.pid else { return false }
        if pinned.pid == getpid() { return KeyboardTarget.local() == pinned }
        guard await reader.same(pinned) else { return false }
        return session.generation == version && pinned == target && front == pinned.pid && !IsSecureEventInputEnabled()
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
        let frame = KeyboardLayout.panel(in: screen.visibleFrame, floating: preferences.floating,
                                         scale: owner?.settings.touchScaleMode.factor ?? 1,
                                         position: preferences.position(screen), avoiding: target.rect)
        panel.show(frame)
    }

    private func drag(_ point: CGPoint, _ phase: NSEvent.EventType) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? panel.window.screen else { return }
        switch panel.drag(point, phase: phase, screen: screen.visibleFrame) {
        case .none: break
        case .hide: dismiss(manual: true)
        case .save(let frame):
            lastScreen = screen
            let size = KeyboardLayout.panel(in: screen.visibleFrame, floating: true,
                                            scale: owner?.settings.touchScaleMode.factor ?? 1, position: nil).size
            let destination = CGRect(x: frame.midX-size.width/2, y: frame.maxY-size.height, width: size.width, height: size.height)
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
        case .key("return", let flags): input = .modifiedReturn(flags)
        case .key("space", _): input = .space
        case .key("backspace", _): input = .erase
        default: input = .direct(stroke)
        }
        session.enqueue(input, language: preferences.language)
    }

    private func press(_ key: KeyFace) {
        guard gate.visible, !locked, !IsSecureEventInputEnabled() else { dismiss(safe: true); return }
        defer { view.needsDisplay = true }
        let language = preferences.language
        var flags: CGEventFlags = []
        if view.command { flags.insert(.maskCommand) }
        if view.shifted { flags.insert(.maskShift) }
        let input: KeyInput
        switch key {
        case .hide: dismiss(manual: true); return
        case .float: preferences.floating.toggle(); return
        case .language: preferences.language = language == .chinese ? .english : .chinese; return
        case .mode: preferences.language = language == .chinese ? .english : (language == .english ? .system : .chinese); return
        case .shift: view.modifiers.toggle(at: CACurrentMediaTime()); return
        case .command: view.modifiers.command.toggle(); return
        case .numbers: view.page = view.page == 0 ? 1 : 0; return
        case .symbols: view.page = view.page == 1 ? 2 : 1; return
        case .tools:
            if owner?.selectedTab == .keystrip && owner?.visualState == .expandedPod { owner?.collapseToOrb() }
            else { owner?.expandPod(tab: .keystrip) }
            return
        case .microphone:
            guard let owner, target?.localEditor == nil else { return }
            let version = session.generation
            Task {
                guard await valid(version) else { return }
                if owner.visualState == .idleOrb { owner.startOrbDictation() }
                else { owner.toggleRecording(for: owner.draftText.isEmpty ? .dictateNew : .dictateAppend) }
            }
            return
        case .glyph(let value): input = view.command ? .direct(.key(value, flags)) : .glyph(value)
        case .cancel: input = .cancel
        case .candidate(let index, let revision): input = .pick(index, revision)
        case .space: input = view.command ? .direct(.key("space", flags)) : .space
        case .erase: input = view.command ? .direct(.key("backspace", flags)) : .erase
        case .enter: input = .modifiedReturn(flags)
        case .left, .right: input = .direct(.key(key == .left ? "left" : "right", flags))
        case .paste: input = .direct(.key("v", .maskCommand))
        case .undo: input = .direct(.key("z", .maskCommand))
        case .redo: input = .direct(.key("z", [.maskCommand, .maskShift]))
        case .separator, .expand: return
        }
        view.modifiers.consume()
        session.enqueue(input, language: language)
    }
}
