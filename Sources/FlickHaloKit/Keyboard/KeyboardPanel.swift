import AppKit
import QuartzCore

/// The current frame is always the next animation's starting point, including
/// during reversals. No run-loop nesting and no display link while idle.
@MainActor
final class KeyboardPanel {
    let window: NonActivatingPanel
    let surface: KeySurface
    var onBounds: (CGRect?) -> Void = { _ in }
    private var link: CADisplayLink?
    private var start = CGRect.zero
    private var end = CGRect.zero
    private var alpha: CGFloat = 0
    private var showing = false
    private var started: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0
    private var dragOrigin: CGPoint?
    private var originFrame = CGRect.zero
    var dragging: Bool { dragOrigin != nil }

    init() {
        let initial = CGRect(x: 0, y: 0, width: 626, height: 278)
        window = NonActivatingPanel(contentRect: initial)
        window.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.ignoresMouseEvents = true
        window.alphaValue = 0
        window.isExcludedFromWindowsMenu = true
        window.title = "轻环触控键盘"
        surface = KeySurface(frame: initial)
        surface.autoresizingMask = [.width, .height]
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: initial)
            glass.cornerRadius = 23
            glass.contentView = surface
            window.contentView = glass
        } else {
            let effect = NSVisualEffectView(frame: initial)
            effect.material = .hudWindow
            effect.state = .active
            effect.blendingMode = .behindWindow
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 23
            effect.layer?.masksToBounds = true
            effect.addSubview(surface)
            window.contentView = effect
        }
    }

    private var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func show(_ frame: CGRect) {
        if showing, end == frame, window.isVisible { return }
        let appearing = !window.isVisible
        if appearing {
            window.setFrame(reduced ? frame : frame.offsetBy(dx: 0, dy: -min(120, frame.height * 0.33)), display: true)
            window.alphaValue = 0
            window.orderFrontRegardless()
        }
        window.ignoresMouseEvents = false
        animate(frame, visible: true, time: appearing ? 0.27 : 0.24)
        onBounds(frame)
    }

    func hide(immediate: Bool) {
        dragOrigin = nil
        window.ignoresMouseEvents = true
        guard window.isVisible else { return }
        if immediate {
            onBounds(nil)
            stop()
            showing = false
            window.alphaValue = 0
            window.orderOut(nil)
        } else if showing {
            let offset: CGFloat = reduced ? 0 : min(104, window.frame.height * 0.28)
            animate(window.frame.offsetBy(dx: 0, dy: -offset), visible: false, time: 0.205)
        }
    }

    private func animate(_ target: CGRect, visible: Bool, time: CFTimeInterval) {
        start = window.frame
        end = target
        alpha = window.alphaValue
        showing = visible
        duration = reduced ? 0.12 : time
        started = CACurrentMediaTime()
        if link == nil {
            let driver = surface.displayLink(target: self, selector: #selector(step))
            driver.add(to: .main, forMode: .common)
            link = driver
        }
    }

    private func stop() { link?.invalidate(); link = nil }
    @objc private func step() {
        let t = min(1, (CACurrentMediaTime() - started)/duration)
        let progress = showing ? 1 - pow(1-t, 3.6) : t * t * (3 - 2*t)
        func interpolate(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b-a)*progress }
        let frame = CGRect(x: interpolate(start.minX,end.minX), y: interpolate(start.minY,end.minY),
                           width: interpolate(start.width,end.width), height: interpolate(start.height,end.height))
        window.setFrame(frame, display: false)
        window.alphaValue = interpolate(alpha, showing ? 1 : 0)
        if t >= 1 {
            stop()
            if !showing { window.orderOut(nil); onBounds(nil) }
        }
    }

    enum Drop { case none, hide, save(CGRect) }
    func drag(_ point: CGPoint, phase: NSEvent.EventType, screen: CGRect) -> Drop {
        if phase == .leftMouseDown {
            stop()
            dragOrigin = point
            originFrame = window.frame
            return .none
        }
        guard let dragOrigin else { return .none }
        let dx = point.x - dragOrigin.x, dy = point.y - dragOrigin.y
        let frame = originFrame.offsetBy(dx: dx, dy: dy)
        let safe = ScreenBoundsGeometry.clampedFrame(for: frame.size, anchorCenter: frame.center, within: screen, margin: 10)
        func damp(_ v: CGFloat) -> CGFloat { v / (1 + abs(v)/32) }
        if phase == .leftMouseUp {
            self.dragOrigin = nil
            end = .zero
            if dy < -65 && -dy > abs(dx) * 1.35 { return .hide }
            if hypot(dx,dy) > 12 { return .save(safe) }
            show(originFrame)
        } else {
            let current = safe.offsetBy(dx: damp(frame.minX-safe.minX), dy: damp(frame.minY-safe.minY))
            window.setFrame(current, display: false)
        }
        return .none
    }
}
