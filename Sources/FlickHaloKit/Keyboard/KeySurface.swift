import AppKit
import QuartzCore

/// One first-mouse tracking surface. Key gaps are part of the neighboring hit
/// rectangles and the originally touched candidate is versioned until release.
@MainActor
final class KeySurface: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    var action: (KeyFace) -> Void = { _ in }
    var handle: (CGPoint, NSEvent.EventType) -> Void = { _, _ in }
    var language = KeyboardLanguage.chinese
    var floating = false
    var page = 0
    var modifiers = KeyboardModifiers()
    var message = ""
    var composition = Composition()
    var revision: UInt64 = 0
    var expanded = false
    var scroll: CGFloat = 0
    var scrollMax: CGFloat = 0
    var candidateViewport = CGRect.zero
    var cells = [KeyCell]()
    var touch = KeyTracking()
    var released = [KeyFace: CFTimeInterval]()
    private var repeatTask: Task<Void, Never>?
    private var flash: CADisplayLink?
    private var dragStart: CGPoint?
    private var scrollStart: CGFloat = 0
    private var swiping = false
    private var moving = false
    private var deferred: (Composition, UInt64)?
    private var direct = [ObjectIdentifier: (face: KeyFace, used: Bool)]()
    private var usingDirect = false
    private var directShift = false
    private var directCommand = false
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

    func update(_ value: Composition, revision: UInt64) {
        if dragStart != nil {
            deferred = (value, revision)
            return
        }
        if value.raw != composition.raw || value.words != composition.words { scroll = 0; expanded = false }
        self.composition = value
        self.revision = revision
        needsDisplay = true
    }

    func cancel() {
        repeatTask?.cancel()
        repeatTask = nil
        touch.cancel()
        dragStart = nil
        deferred = nil
        moving = false
        usingDirect = false
        direct.removeAll()
        directShift = false
        directCommand = false
        modifiers = .init()
        released.removeAll()
        flash?.invalidate()
        flash = nil
        expanded = false
        scroll = 0
        needsDisplay = true
    }

    private func hit(_ point: CGPoint) -> KeyFace? {
        guard bounds.contains(point) else { return nil }
        if point.y >= KeyboardLayout.top(bounds.size), !expanded {
            return KeyboardLayout.keys(size: bounds.size, page: page, chinese: language == .chinese, shifted: shifted)
                .first { $0.rect.contains(point) }?.face
        }
        return cells.first { cell in
            if case .candidate = cell.face, !candidateViewport.contains(point) { return false }
            return cell.rect.contains(point)
        }?.face
    }

    private func pulse(_ face: KeyFace?) {
        if let face {
            released[face] = CACurrentMediaTime()
            if flash == nil {
                let link = displayLink(target: self, selector: #selector(tick))
                flash = link
                link.add(to: .main, forMode: .common)
            }
        }
        needsDisplay = true
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        released = released.filter { now - $0.value < 0.11 }
        needsDisplay = true
        if released.isEmpty { flash?.invalidate(); flash = nil }
    }

    override func mouseDown(with event: NSEvent) {
        if usingDirect { return }
        let point = convert(event.locationInWindow, from: nil)
        if point.y < KeyboardLayout.handle(bounds.size) {
            moving = true
            handle(NSEvent.mouseLocation, .leftMouseDown)
            return
        }
        begin(point)
    }

    private func begin(_ point: CGPoint) {
        repeatTask?.cancel()
        swiping = false
        if !composition.raw.isEmpty, candidateViewport.contains(point) {
            dragStart = point
            scrollStart = scroll
        }
        guard let key = hit(point) else { return }
        touch.begin(key, x: point.x)
        needsDisplay = true
        if key == .erase {
            action(key)
            repeatTask = TouchRepeat.start { [weak self] in self?.action(.erase) }
        } else if key == .space {
            repeatTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(340))
                guard !Task.isCancelled, let self, self.touch.current == .space else { return }
                _ = self.touch.scrub(point.x)
                self.needsDisplay = true
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if usingDirect { return }
        if moving { handle(NSEvent.mouseLocation, .leftMouseDragged); return }
        drag(convert(event.locationInWindow, from: nil))
    }

    private func drag(_ point: CGPoint) {
        if let dragStart {
            let delta = expanded ? dragStart.y - point.y : dragStart.x - point.x
            if swiping || abs(delta) > 6 {
                swiping = true
                scroll = min(scrollMax, max(0, scrollStart + delta))
                touch.cancel()
                needsDisplay = true
                return
            }
        }
        if touch.scrubbed {
            let steps = touch.scrub(point.x)
            for _ in 0..<min(12, abs(steps)) { action(steps < 0 ? .left : .right) }
            return
        }
        let old = touch.current
        touch.move(hit(point))
        if touch.current != old {
            repeatTask?.cancel()
            pulse(old)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if usingDirect { return }
        if moving { moving = false; handle(NSEvent.mouseLocation, .leftMouseUp); return }
        finish(convert(event.locationInWindow, from: nil))
    }

    private func finish(_ point: CGPoint) {
        repeatTask?.cancel()
        drag(point)
        dragStart = nil
        pulse(touch.current)
        let chosen = touch.end()
        if let deferred {
            self.deferred = nil
            update(deferred.0, revision: deferred.1)
        }
        guard let chosen, !swiping else { return }
        if chosen == .expand {
            expanded.toggle()
            scroll = 0
            needsDisplay = true
        } else { action(chosen) }
    }

    override func scrollWheel(with event: NSEvent) {
        guard !composition.raw.isEmpty else { return }
        let delta = expanded || abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
            ? event.scrollingDeltaY : event.scrollingDeltaX
        scroll = min(scrollMax, max(0, scroll - delta * (event.hasPreciseScrollingDeltas ? 1 : 18)))
        needsDisplay = true
    }

    // For drivers exposing native direct touches, a held modifier also works
    // with a second finger. Indirect trackpad touches stay on the mouse path.
    override func touchesBegan(with event: NSEvent) {
        for t in event.touches(matching: .began, in: self) where t.type == .direct {
            let point = t.location(in: self)
            guard let key = hit(point) else { continue }
            usingDirect = true
            if key == .shift || key == .command {
                direct[ObjectIdentifier(t.identity)] = (key, false)
                if key == .shift { directShift = true } else { directCommand = true }
            } else {
                for id in direct.keys { direct[id]?.used = true }
                if touch.started == nil { begin(point) }
            }
            needsDisplay = true
        }
    }
    override func touchesMoved(with event: NSEvent) {
        for t in event.touches(matching: .moved, in: self) where direct[ObjectIdentifier(t.identity)] == nil {
            drag(t.location(in: self))
        }
    }
    override func touchesEnded(with event: NSEvent) {
        for t in event.touches(matching: .ended, in: self) {
            if let modifier = direct.removeValue(forKey: ObjectIdentifier(t.identity)) {
                if modifier.face == .shift { directShift = false } else { directCommand = false }
                if !modifier.used { action(modifier.face) }
            } else { finish(t.location(in: self)) }
        }
        if direct.isEmpty && touch.started == nil { usingDirect = false }
        needsDisplay = true
    }
    override func touchesCancelled(with event: NSEvent) { usingDirect = false; cancel() }

    override func draw(_ dirtyRect: NSRect) { paint() }
}
