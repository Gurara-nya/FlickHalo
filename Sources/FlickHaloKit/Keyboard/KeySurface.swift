import AppKit
import QuartzCore

/// One first-mouse tracking surface with cached resting layer, dirty-rect partial
/// invalidation, and two-finger rollover for smooth tablet typing.
@MainActor
final class KeySurface: NSView {
    struct LayoutCacheKey: Equatable {
        let width: Int
        let height: Int
        let page: Int
        let split: Bool
        let chinese: Bool
        let shifted: Bool
    }

    struct SurfaceCacheKey: Equatable {
        let width: Int
        let height: Int
        let scale: Int
        let page: Int
        let split: Bool
        let language: KeyboardLanguage
        let shifted: Bool
        let caps: Bool
        let command: Bool
        let dark: Bool
        let strong: Bool
        let solid: Bool
        let expanded: Bool
        let symbolDrawer: Bool
        let secureMode: Bool
        let keyFlicks: Bool
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    var action: (KeyFace) -> Void = { _ in }
    var handle: (CGPoint, NSEvent.EventType) -> Void = { _, _ in }
    var onTouchActivity: () -> Void = {}
    var language = KeyboardLanguage.chinese
    var floating = false
    var onOpeningChanged: () -> Void = {}
    var onCancel: () -> Void = {}
    var split = false { didSet { if oldValue != split { needsDisplay = true; onOpeningChanged() } } }
    var secureMode = false { didSet { if oldValue != secureMode { needsDisplay = true } } }
    var keyFlicks = true
    var page = 0 { didSet { if oldValue != page { needsDisplay = true } } }
    var modifiers = KeyboardModifiers() {
        didSet {
            if oldValue.shift != modifiers.shift || oldValue.caps != modifiers.caps || oldValue.command != modifiers.command {
                needsDisplay = true
            }
        }
    }
    var message = ""
    var composition = Composition()
    var revision: UInt64 = 0
    var expanded = false { didSet { if oldValue != expanded { onOpeningChanged() } } }
    var symbolDrawer = false { didSet { if oldValue != symbolDrawer { needsDisplay = true; onOpeningChanged() } } }
    var symbolCategory: SymbolCategory = .common
    var activeFlick: String?
    var scroll: CGFloat = 0
    var scrollMax: CGFloat = 0
    var candidateViewport = CGRect.zero
    var toolbarCells = [KeyCell]()
    var touch = KeyTracking()
    var released = [KeyFace: CFTimeInterval]()
    var restingCache: (key: SurfaceCacheKey, image: CGImage)?
    private var layoutCache: (key: LayoutCacheKey, cells: [KeyCell])?
    private var repeatTask: Task<Void, Never>?
    private var flash: CADisplayLink?
    private var pressOrigin: CGPoint?
    private var dragStart: CGPoint?
    private var scrollStart: CGFloat = 0
    private var swiping = false
    private var moving = false
    private var deferred: (Composition, UInt64)?
    private var direct = [TouchIdentityKey: (face: KeyFace, used: Bool)]()
    private var contactWindows = [TouchIdentityKey: Int]()
    private var activeDirectID: TouchIdentityKey?
    private var activeDirectPoint: CGPoint = .zero
    private var movingDirectID: TouchIdentityKey?
    private var lastMovingPoint: CGPoint?
    private var usingDirect = false
    private var lastDirectEndTime: CFTimeInterval = 0
    private var directShift: Bool { direct.values.contains { $0.face == .shift } }
    private var directCommand: Bool { direct.values.contains { $0.face == .command } }
    var shifted: Bool { modifiers.shift || directShift }
    var command: Bool { modifiers.command || directCommand }

    override init(frame: CGRect) {
        super.init(frame: frame)
        allowedTouchTypes = [.direct]
        wantsLayer = true
        layer?.cornerRadius = 23
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        setAccessibilityLabel("轻环触控键盘")
    }
    required init?(coder: NSCoder) { fatalError() }

    func cachedKeys() -> [KeyCell] {
        let effectiveChinese = language == .chinese && !secureMode
        let key = LayoutCacheKey(
            width: Int(bounds.width.rounded()),
            height: Int(bounds.height.rounded()),
            page: page,
            split: split,
            chinese: effectiveChinese,
            shifted: shifted
        )
        if let layoutCache, layoutCache.key == key {
            return layoutCache.cells
        }
        let cells = KeyboardLayout.keys(size: bounds.size, page: page, chinese: effectiveChinese, shifted: shifted, split: split)
        layoutCache = (key, cells)
        return cells
    }

    func invalidateFace(_ face: KeyFace?) {
        guard let face else { return }
        // Shift and split Space have two targets. Invalidate each separately
        // instead of combining them into a rectangle spanning the whole row.
        let cells = cachedKeys()
        let bottom = cells.last?.rect.minY ?? bounds.height
        for cell in cells where cell.face == face && ((!expanded && !symbolDrawer) || cell.rect.minY >= bottom) {
            setNeedsDisplay(cell.rect.insetBy(dx: -4, dy: -4))
        }
        for cell in toolbarCells where cell.face == face {
            setNeedsDisplay(cell.rect.insetBy(dx: -4, dy: -4))
        }
    }

    private func invalidateHeader() {
        let h = (expanded || symbolDrawer) ? (cachedKeys().last?.rect.minY ?? bounds.height) : KeyboardLayout.top(bounds.size)
        setNeedsDisplay(CGRect(x: 0, y: 0, width: bounds.width, height: h + 4))
    }

    func update(_ value: Composition, revision: UInt64) {
        if dragStart != nil {
            deferred = (value, revision)
            return
        }
        let wasComposing = !composition.raw.isEmpty
        let nowComposing = !value.raw.isEmpty
        let wasExpanded = expanded
        let wasDrawer = symbolDrawer
        if value.raw != composition.raw || value.words != composition.words { scroll = 0; expanded = false }
        if nowComposing && symbolDrawer { symbolDrawer = false }
        self.composition = value
        self.revision = revision
        if wasExpanded != expanded || wasDrawer != symbolDrawer {
            needsDisplay = true
        } else {
            invalidateHeader()
            if wasComposing != nowComposing { invalidateFace(.space) }
        }
    }

    func cancel() {
        onCancel()
        cancelContacts()
        modifiers = .init()
        released.removeAll()
        flash?.invalidate()
        flash = nil
        expanded = false
        symbolDrawer = false
        scroll = 0
        needsDisplay = true
    }

    func cancelContacts() {
        repeatTask?.cancel()
        repeatTask = nil
        touch.cancel()
        pressOrigin = nil
        activeFlick = nil
        dragStart = nil
        deferred = nil
        moving = false
        usingDirect = false
        activeDirectID = nil
        movingDirectID = nil
        lastMovingPoint = nil
        direct.removeAll()
        contactWindows.removeAll()
        needsDisplay = true
    }

    private func hit(_ point: CGPoint) -> KeyFace? {
        guard bounds.contains(point) else { return nil }
        if point.y >= KeyboardLayout.top(bounds.size), !expanded, !symbolDrawer {
            return cachedKeys().first { $0.rect.contains(point) }?.face
        }
        if (expanded || symbolDrawer), let bottom = cachedKeys().last?.rect.minY, point.y >= bottom {
            return cachedKeys().first { $0.rect.minY >= bottom && $0.rect.contains(point) }?.face
        }
        return toolbarCells.first { cell in
            if case .candidate = cell.face, !candidateViewport.contains(point) { return false }
            if symbolDrawer {
                switch cell.face {
                case .symbolCategory, .symbolDrawer, .erase:
                    return cell.rect.contains(point)
                default:
                    return candidateViewport.contains(point) && cell.rect.contains(point)
                }
            }
            return cell.rect.contains(point)
        }?.face
    }

    private func pulse(_ face: KeyFace?) {
        guard let face else { return }
        released[face] = CACurrentMediaTime()
        invalidateFace(face)
        if flash == nil {
            let link = displayLink(target: self, selector: #selector(tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            flash = link
            link.add(to: .main, forMode: .common)
        }
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        for face in released.keys { invalidateFace(face) }
        released = released.filter { now - $0.value < 0.11 }
        if released.isEmpty { flash?.invalidate(); flash = nil }
    }

    private func isHandlePoint(_ point: CGPoint) -> Bool {
        if point.y < KeyboardLayout.handle(bounds.size) { return true }
        if composition.raw.isEmpty, !symbolDrawer, point.y < KeyboardLayout.top(bounds.size), hit(point) == nil { return true }
        return false
    }

    private func localPoint(for event: NSEvent, touch: NSTouch? = nil) -> CGPoint {
        guard let source = event.window, let window, source !== window, let view = source.contentView else {
            return touch?.location(in: self) ?? convert(event.locationInWindow, from: nil)
        }
        let point = touch.map { view.convert($0.location(in: view), to: nil) } ?? event.locationInWindow
        let screen = source.convertPoint(toScreen: point)
        return convert(window.convertPoint(fromScreen: screen), from: nil)
    }

    private func touchView(_ event: NSEvent) -> NSView {
        event.window === window ? self : (event.window?.contentView ?? self)
    }

    override func mouseDown(with event: NSEvent) {
        onTouchActivity()
        if usingDirect || CACurrentMediaTime() - lastDirectEndTime < 0.08 { return }
        let point = localPoint(for: event)
        if isHandlePoint(point) {
            moving = true
            handle(NSEvent.mouseLocation, .leftMouseDown)
            return
        }
        begin(point)
    }

    private func begin(_ point: CGPoint) {
        repeatTask?.cancel()
        swiping = false
        pressOrigin = point
        activeFlick = nil
        if (!composition.raw.isEmpty || symbolDrawer), candidateViewport.contains(point) {
            dragStart = point
            scrollStart = scroll
        }
        guard let key = hit(point) else { return }
        touch.begin(key, x: point.x, y: point.y)
        invalidateFace(key)
        if key == .erase {
            action(key)
            repeatTask = TouchRepeat.start { [weak self] in self?.action(.erase) }
        } else if key == .space {
            repeatTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(340))
                guard !Task.isCancelled, let self, self.touch.current == .space else { return }
                _ = self.touch.scrub2D(point)
                self.invalidateFace(.space)
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if usingDirect || CACurrentMediaTime() - lastDirectEndTime < 0.08 { return }
        if moving { handle(NSEvent.mouseLocation, .leftMouseDragged); return }
        drag(localPoint(for: event))
    }

    private func drag(_ point: CGPoint) {
        if let dragStart {
            let vertical = expanded || symbolDrawer
            let delta = vertical ? dragStart.y - point.y : dragStart.x - point.x
            if swiping || abs(delta) > 8 {
                swiping = true
                let next = min(scrollMax, max(0, scrollStart + delta))
                if next != scroll {
                    scroll = next
                    invalidateHeader()
                }
                if let prev = touch.current {
                    touch.cancel()
                    invalidateFace(prev)
                }
                return
            }
        }
        if touch.scrubbed {
            let (dx, dy) = touch.scrub2D(point)
            for _ in 0..<min(12, abs(dx)) { action(dx < 0 ? .left : .right) }
            for _ in 0..<min(6, abs(dy)) { action(dy < 0 ? .up : .down) }
            return
        }
        // iPadOS-style Key Flicks: pull down on a Page-0 letter/punctuation key to enter its secondary digit/symbol.
        if keyFlicks, page == 0, !symbolDrawer, !expanded,
           let startFace = touch.started,
           let flick = KeyboardLayout.flickGlyph(for: startFace, chinese: language == .chinese && !secureMode),
           let origin = pressOrigin {
            let dy = point.y - origin.y
            let dx = abs(point.x - origin.x)
            if dy >= 22 && dy > dx * 1.25 {
                if activeFlick != flick || touch.current != startFace {
                    let old = touch.current
                    activeFlick = flick
                    touch.move(startFace)
                    invalidateFace(old)
                    invalidateFace(startFace)
                }
                return
            } else if activeFlick != nil && dy < 14 {
                activeFlick = nil
                invalidateFace(startFace)
            }
        }
        let old = touch.current
        touch.move(hit(point))
        if touch.current != old {
            repeatTask?.cancel()
            activeFlick = nil
            pulse(old)
            invalidateFace(touch.current)
        }
    }

    override func mouseUp(with event: NSEvent) {
        onTouchActivity()
        if usingDirect || CACurrentMediaTime() - lastDirectEndTime < 0.08 { return }
        if moving { moving = false; handle(NSEvent.mouseLocation, .leftMouseUp); return }
        finish(localPoint(for: event))
    }

    private func finish(_ point: CGPoint) {
        repeatTask?.cancel()
        drag(point)
        dragStart = nil
        pressOrigin = nil
        let committedFlick = activeFlick
        activeFlick = nil
        let wasScrubbed = touch.scrubbed
        let currentFace = touch.current
        pulse(currentFace)
        let chosen = touch.end()
        if wasScrubbed { invalidateFace(.space) }
        if let deferred {
            self.deferred = nil
            update(deferred.0, revision: deferred.1)
        }
        guard !swiping else { return }
        if let committedFlick {
            action(.glyph(committedFlick))
            return
        }
        guard let chosen else { return }
        switch chosen {
        case .expand:
            expanded.toggle()
            scroll = 0
            needsDisplay = true
        case .symbolDrawer:
            symbolDrawer.toggle()
            if symbolDrawer { expanded = false }
            scroll = 0
            needsDisplay = true
        case .symbolCategory(let category):
            if symbolCategory != category {
                symbolCategory = category
                scroll = 0
                needsDisplay = true
            }
        default:
            action(chosen)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard !composition.raw.isEmpty || symbolDrawer else { return }
        let vertical = expanded || symbolDrawer
        let delta = vertical || abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
            ? event.scrollingDeltaY : event.scrollingDeltaX
        let next = min(scrollMax, max(0, scroll - delta * (event.hasPreciseScrollingDeltas ? 1 : 18)))
        if next != scroll {
            scroll = next
            invalidateHeader()
        }
    }

    private func screenPoint(for localPoint: CGPoint) -> CGPoint {
        guard let window else { return NSEvent.mouseLocation }
        return window.convertPoint(toScreen: convert(localPoint, to: nil))
    }

    // Native direct touches support handle dragging, candidate swiping, modifier chording,
    // and two-finger rollover so fast tablet typing never drops overlapping taps.
    override func touchesBegan(with event: NSEvent) {
        let began = event.touches(matching: .began, in: touchView(event)).filter { $0.type == .direct }
        guard !began.isEmpty else { return }
        onTouchActivity()
        if !usingDirect {
            // Cancel any in-flight synthesized mouse interaction before taking over via direct touch.
            if moving {
                moving = false
                handle(NSEvent.mouseLocation, .leftMouseUp)
            }
            if touch.started != nil {
                repeatTask?.cancel()
                repeatTask = nil
                touch.cancel()
                dragStart = nil
            }
        }
        for t in began {
            let id = TouchIdentityKey(t.identity)
            let point = localPoint(for: event, touch: t)
            contactWindows[id] = event.windowNumber
            if isHandlePoint(point), movingDirectID == nil, activeDirectID == nil {
                usingDirect = true
                movingDirectID = id
                let sp = screenPoint(for: point)
                lastMovingPoint = sp
                handle(sp, .leftMouseDown)
                continue
            }
            let inCandidates = (!composition.raw.isEmpty || symbolDrawer) && candidateViewport.contains(point)
            let key = hit(point)
            guard key != nil || inCandidates else { continue }
            usingDirect = true
            if let key, key == .shift || key == .command {
                direct[id] = (key, false)
                needsDisplay = true
            } else {
                for modID in direct.keys { direct[modID]?.used = true }
                // Two-finger rollover: commit previous finger's key before starting the new one.
                if activeDirectID != nil && !touch.scrubbed && dragStart == nil {
                    finish(activeDirectPoint)
                    activeDirectID = nil
                }
                if activeDirectID == nil {
                    activeDirectID = id
                    activeDirectPoint = point
                    begin(point)
                }
            }
        }
    }

    override func touchesMoved(with event: NSEvent) {
        for t in event.touches(matching: .moved, in: touchView(event)) where t.type == .direct {
            let id = TouchIdentityKey(t.identity)
            let point = localPoint(for: event, touch: t)
            if id == movingDirectID {
                let sp = screenPoint(for: point)
                lastMovingPoint = sp
                handle(sp, .leftMouseDragged)
            } else if id == activeDirectID {
                activeDirectPoint = point
                drag(point)
            }
        }
    }

    override func touchesEnded(with event: NSEvent) {
        onTouchActivity()
        let hadModifierBefore = directShift || directCommand
        for t in event.touches(matching: [.ended, .cancelled], in: touchView(event)) where t.type == .direct {
            let id = TouchIdentityKey(t.identity)
            let point = localPoint(for: event, touch: t)
            let cancelled = t.phase == .cancelled
            if id == movingDirectID {
                movingDirectID = nil
                let sp = screenPoint(for: point)
                lastMovingPoint = nil
                handle(sp, .leftMouseUp)
            } else if let modifier = direct.removeValue(forKey: id) {
                if !cancelled, !modifier.used, hit(point) == modifier.face {
                    action(modifier.face)
                }
                needsDisplay = true
            } else if id == activeDirectID {
                activeDirectID = nil
                if cancelled {
                    repeatTask?.cancel()
                    repeatTask = nil
                    let prev = touch.current
                    touch.cancel()
                    dragStart = nil
                    invalidateFace(prev)
                } else {
                    finish(point)
                }
            }
        }
        // Reconcile against live touching set so a missed/stale touch identity can never leave Command/Shift stuck.
        let localIDs = Set(event.touches(matching: .touching, in: touchView(event))
            .filter { $0.type == .direct }.map { TouchIdentityKey($0.identity) })
        // Each input region reports only its own contacts. A lift on the right
        // must not release Shift held by a finger in the left window.
        contactWindows = contactWindows.filter { $0.value != event.windowNumber || localIDs.contains($0.key) }
        let liveIDs = contactWindows.keys
        let prunedDirect = direct.filter { liveIDs.contains($0.key) }
        if prunedDirect.count != direct.count {
            direct = prunedDirect
            needsDisplay = true
        }
        if let activeDirectID, !liveIDs.contains(activeDirectID) {
            self.activeDirectID = nil
        }
        if let movingDirectID, !liveIDs.contains(movingDirectID) {
            self.movingDirectID = nil
            let sp = lastMovingPoint ?? NSEvent.mouseLocation
            lastMovingPoint = nil
            handle(sp, .leftMouseUp)
        }
        if liveIDs.isEmpty {
            direct.removeAll()
            activeDirectID = nil
            movingDirectID = nil
            lastMovingPoint = nil
            usingDirect = false
            lastDirectEndTime = CACurrentMediaTime()
            if hadModifierBefore { needsDisplay = true }
        }
    }

    override func touchesCancelled(with event: NSEvent) {
        onTouchActivity()
        lastDirectEndTime = CACurrentMediaTime()
        usingDirect = false
        cancel()
    }

    override func draw(_ dirtyRect: NSRect) { paint(in: dirtyRect) }
}
