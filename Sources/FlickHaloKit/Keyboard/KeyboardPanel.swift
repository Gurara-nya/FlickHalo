import AppKit
import QuartzCore

/// GPU-composited show/hide animations keep the window frame fixed so WindowServer
/// never re-allocates backing stores or recomputes shadows per frame.
@MainActor
final class KeyboardPanel {
    let window: NonActivatingPanel
    let surface: KeySurface
    private let container: NSView
    var onBounds: (CGRect?) -> Void = { _ in }
    private var end = CGRect.zero
    private var showing = false
    private var animGeneration: UInt64 = 0
    private var dragOrigin: CGPoint?
    private var originFrame = CGRect.zero
    private var maxUpwardDy: CGFloat = 0
    var dragging: Bool { dragOrigin != nil }

    init() {
        let initial = CGRect(x: 0, y: 0, width: 626, height: 278)
        window = NonActivatingPanel(contentRect: initial, useShadow: false)
        window.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.becomesKeyOnlyIfNeeded = false
        window.ignoresMouseEvents = true
        window.alphaValue = 1
        window.isExcludedFromWindowsMenu = true
        window.title = "轻环触控键盘"

        let root = NSView(frame: initial)
        root.wantsLayer = true
        root.autoresizingMask = [.width, .height]

        container = NSView(frame: initial)
        container.wantsLayer = true
        container.autoresizingMask = [.width, .height]
        container.layer?.opacity = 0

        surface = KeySurface(frame: initial)
        surface.autoresizingMask = [.width, .height]

        if RenderPerformance.preferLightweightBackdrop {
            container.addSubview(surface)
        } else if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: initial)
            glass.autoresizingMask = [.width, .height]
            glass.cornerRadius = 23
            glass.contentView = surface
            container.addSubview(glass)
        } else {
            let effect = NSVisualEffectView(frame: initial)
            effect.autoresizingMask = [.width, .height]
            effect.material = .hudWindow
            effect.state = .active
            effect.blendingMode = .behindWindow
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 23
            effect.layer?.masksToBounds = true
            effect.addSubview(surface)
            container.addSubview(effect)
        }

        root.addSubview(container)
        window.contentView = root
        surface.onOpeningChanged = { [weak self] in self?.updateOpening() }
        surface.onCancel = { [weak self] in
            guard let self, self.dragging else { return }
            self.dragOrigin = nil
            self.end = .zero
            self.window.setFrameOrigin(self.originFrame.origin)
            self.container.layer?.opacity = 1
        }
    }

    // A transparent pixel in an NSPanel still intercepts clicks. In split mode
    // the drawing window ignores events and three borderless child windows
    // receive input only over the two banks and the shared toolbar.
    private var inputPanels: [NonActivatingPanel] = []

    private func clearInputPanels() {
        guard !inputPanels.isEmpty else { return }
        surface.cancelContacts()
        for panel in inputPanels {
            window.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        inputPanels.removeAll()
    }

    private func updateOpening() {
        guard showing, surface.split, !surface.expanded, !surface.symbolDrawer, container.bounds.width >= 740 else {
            clearInputPanels()
            container.layer?.mask = nil
            window.ignoresMouseEvents = !showing
            return
        }
        let bounds = container.bounds
        let gap = KeyboardLayout.splitOpening(bounds.size).integral
        let path = CGMutablePath()
        path.addRect(bounds)
        path.addRect(gap)
        let mask = CAShapeLayer()
        mask.frame = bounds
        mask.path = path
        mask.fillRule = .evenOdd
        container.layer?.mask = mask
        window.ignoresMouseEvents = true
        let regions = [
            CGRect(x: 0, y: 0, width: gap.minX, height: gap.height),
            CGRect(x: gap.maxX, y: 0, width: bounds.width - gap.maxX, height: gap.height),
            CGRect(x: 0, y: gap.maxY, width: bounds.width, height: bounds.height - gap.height)
        ]
        for (index, region) in regions.enumerated() {
            let frame = window.convertToScreen(region)
            if inputPanels.indices.contains(index) {
                inputPanels[index].setFrame(frame, display: false)
            } else {
                let panel = NonActivatingPanel(contentRect: frame, useShadow: false)
                panel.level = window.level
                // A completely clear child is omitted from WindowServer hit testing.
                panel.backgroundColor = NSColor(white: 0, alpha: 0.01)
                panel.animationBehavior = .none
                panel.isReleasedWhenClosed = false
                panel.isExcludedFromWindowsMenu = true
                panel.contentView = KeyboardInputRegion(surface: surface, size: region.size)
                window.addChildWindow(panel, ordered: .above)
                inputPanels.append(panel)
            }
        }
    }

    private var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func currentVisualState() -> (offsetY: CGFloat, opacity: Float) {
        guard let layer = container.layer else { return (0, 0) }
        let source = layer.presentation() ?? layer
        return (source.transform.m42, source.opacity)
    }

    func show(_ frame: CGRect) {
        if showing, end == frame, window.isVisible { return }
        let appearing = !window.isVisible
        let current = appearing ? (offsetY: reduced ? 0 : -min(96, frame.height * 0.28), opacity: Float(0))
                                : currentVisualState()
        animGeneration &+= 1
        showing = true
        end = frame

        if window.frame.size == frame.size {
            if window.frame.origin != frame.origin { window.setFrameOrigin(frame.origin) }
        } else {
            window.setFrame(frame, display: false)
        }
        window.alphaValue = 1
        updateOpening()

        if let layer = container.layer {
            layer.removeAllAnimations()
            let needsAnimation = appearing || abs(current.offsetY) > 0.5 || current.opacity < 0.99
            if !needsAnimation {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.transform = CATransform3DIdentity
                layer.opacity = 1
                CATransaction.commit()
                window.orderFrontRegardless()
            } else {
                if appearing {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    layer.transform = CATransform3DMakeTranslation(0, current.offsetY, 0)
                    layer.opacity = current.opacity
                    CATransaction.commit()
                    window.orderFrontRegardless()
                } else {
                    window.orderFrontRegardless()
                }

                let duration: CFTimeInterval = reduced ? 0.11 : (appearing ? 0.22 : 0.16)
                let timing = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)

                let move = CABasicAnimation(keyPath: "transform.translation.y")
                move.fromValue = current.offsetY
                move.toValue = CGFloat(0)
                move.duration = duration
                move.timingFunction = timing

                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = current.opacity
                fade.toValue = Float(1)
                fade.duration = duration * 0.78
                fade.timingFunction = timing

                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.transform = CATransform3DIdentity
                layer.opacity = 1
                CATransaction.commit()

                layer.add(move, forKey: "slide")
                layer.add(fade, forKey: "fade")
            }
        } else {
            window.orderFrontRegardless()
        }
        onBounds(frame)
    }

    func hide(immediate: Bool) {
        dragOrigin = nil
        guard showing || immediate else { return }
        clearInputPanels()
        window.ignoresMouseEvents = true
        guard window.isVisible else {
            showing = false
            return
        }
        animGeneration &+= 1
        let generation = animGeneration
        if immediate {
            showing = false
            container.layer?.removeAllAnimations()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            container.layer?.transform = CATransform3DIdentity
            container.layer?.opacity = 0
            CATransaction.commit()
            window.orderOut(nil)
            onBounds(nil)
        } else if showing {
            showing = false
            let current = currentVisualState()
            let targetOffset: CGFloat = reduced ? 0 : -min(88, window.frame.height * 0.25)
            let duration: CFTimeInterval = reduced ? 0.10 : 0.17
            guard let layer = container.layer else {
                window.orderOut(nil)
                onBounds(nil)
                return
            }
            let timing = CAMediaTimingFunction(name: .easeInEaseOut)
            let move = CABasicAnimation(keyPath: "transform.translation.y")
            move.fromValue = current.offsetY
            move.toValue = targetOffset
            move.duration = duration
            move.timingFunction = timing

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = current.opacity
            fade.toValue = Float(0)
            fade.duration = duration
            fade.timingFunction = timing

            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.animGeneration == generation, !self.showing else { return }
                    self.window.orderOut(nil)
                    self.onBounds(nil)
                }
            }
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DMakeTranslation(0, targetOffset, 0)
            layer.opacity = 0
            layer.add(move, forKey: "slide")
            layer.add(fade, forKey: "fade")
            CATransaction.commit()
        }
    }

    enum Drop { case none, hide, save(frame: CGRect, rawDeltaX: CGFloat, originFrame: CGRect) }
    func drag(_ point: CGPoint, phase: NSEvent.EventType, screen: CGRect) -> Drop {
        if phase == .leftMouseDown {
            animGeneration &+= 1
            if let layer = container.layer {
                layer.removeAllAnimations()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.transform = CATransform3DIdentity
                layer.opacity = 1
                CATransaction.commit()
            }
            dragOrigin = point
            originFrame = window.frame
            maxUpwardDy = 0
            return .none
        }
        guard let dragOrigin else { return .none }
        let dx = point.x - dragOrigin.x, dy = point.y - dragOrigin.y
        maxUpwardDy = max(maxUpwardDy, dy)
        let frame = originFrame.offsetBy(dx: dx, dy: dy)
        let safe = ScreenBoundsGeometry.clampedFrame(for: frame.size, anchorCenter: frame.center, within: screen, margin: 10)
        func damp(_ v: CGFloat) -> CGFloat { v / (1 + abs(v)/32) }
        if phase == .leftMouseUp {
            self.dragOrigin = nil
            end = .zero
            let outcome = KeyboardLayout.resolveDrag(
                originFrame: originFrame,
                delta: CGPoint(x: dx, y: dy),
                maxUpwardDy: maxUpwardDy,
                screen: screen
            )
            switch outcome {
            case .hide:
                return .hide
            case .save(let saved):
                if let layer = container.layer {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    layer.opacity = 1
                    CATransaction.commit()
                }
                return .save(frame: saved, rawDeltaX: dx, originFrame: originFrame)
            case .stay:
                if let layer = container.layer {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    layer.opacity = 1
                    CATransaction.commit()
                }
                window.setFrameOrigin(originFrame.origin)
                end = originFrame
            }
        } else {
            let current = safe.offsetBy(dx: damp(frame.minX - safe.minX), dy: damp(frame.minY - safe.minY))
            window.setFrameOrigin(current.origin)
            let startedAtBottom = originFrame.minY <= screen.minY + 28
            let pullingToHide = startedAtBottom && maxUpwardDy < 24 && dy < -20 && -dy > abs(dx) * 1.65
            let targetOpacity: Float = pullingToHide
                ? Float(max(0.55, 1.0 - ((-dy - 20) / 68) * 0.45))
                : 1.0
            if let layer = container.layer, abs(layer.opacity - targetOpacity) > 0.01 {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.opacity = targetOpacity
                CATransaction.commit()
            }
        }
        return .none
    }
}

/// Keeps one composition, one repeat timer and one modifier state across both thumbs.
@MainActor
private final class KeyboardInputRegion: NSView {
    private weak var surface: KeySurface?

    init(surface: KeySurface, size: CGSize) {
        self.surface = surface
        super.init(frame: CGRect(origin: .zero, size: size))
        allowedTouchTypes = [.direct]
        autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) { surface?.mouseDown(with: event) }
    override func mouseDragged(with event: NSEvent) { surface?.mouseDragged(with: event) }
    override func mouseUp(with event: NSEvent) { surface?.mouseUp(with: event) }
    override func scrollWheel(with event: NSEvent) { surface?.scrollWheel(with: event) }
    override func touchesBegan(with event: NSEvent) { surface?.touchesBegan(with: event) }
    override func touchesMoved(with event: NSEvent) { surface?.touchesMoved(with: event) }
    override func touchesEnded(with event: NSEvent) { surface?.touchesEnded(with: event) }
    override func touchesCancelled(with event: NSEvent) { surface?.touchesCancelled(with: event) }
}
