import AppKit
import QuartzCore

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

/// Value-equality wrapper for AppKit `NSTouch.identity` (which must be compared via `isEqual:`,
/// not pointer identity `ObjectIdentifier`).
struct TouchIdentityKey: Hashable {
    private let identity: any NSObjectProtocol & NSCopying

    init(_ identity: any NSObjectProtocol & NSCopying) {
        self.identity = identity
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identity.isEqual(rhs.identity)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(identity.hash)
    }
}

public enum ScreenBoundsGeometry {
    public static func clampedFrame(
        for targetSize: CGSize,
        anchorCenter: CGPoint,
        within visibleFrame: CGRect,
        margin: CGFloat = 12
    ) -> CGRect {
        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - targetSize.width - margin)
        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - targetSize.height - margin)

        let rawX = anchorCenter.x - targetSize.width / 2
        let rawY = anchorCenter.y - targetSize.height / 2

        let clampedX = min(max(rawX, minX), maxX)
        let clampedY = min(max(rawY, minY), maxY)
        return CGRect(x: round(clampedX), y: round(clampedY), width: targetSize.width, height: targetSize.height)
    }
}

/// Non-activating floating HUD panel designed specifically for touchscreens without physical keyboards.
/// Clicking or dragging anywhere on this panel will NEVER steal active cursor/keyboard focus from the underlying app.
public final class NonActivatingPanel: NSPanel {
    public var allowKeyFocusTemporarily: Bool = false

    public init(contentRect: NSRect, useShadow: Bool = true) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        self.isFloatingPanel = true
        self.level = .popUpMenu
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = useShadow && !RenderPerformance.preferLightweightBackdrop
        self.hidesOnDeactivate = false
        self.becomesKeyOnlyIfNeeded = true
        self.isMovableByWindowBackground = false
        self.animationBehavior = .utilityWindow
    }

    /// NSWindow.setFrame(animate: true) runs a nested event loop that delays
    /// microphone startup. Animate the frame asynchronously with the content.
    func transition(to target: CGRect, animated: Bool = true) {
        guard frame != target else { return }
        if !animated || !isVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            if frame.size == target.size {
                setFrameOrigin(target.origin)
            } else {
                setFrame(target, display: true)
            }
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = target.width < frame.width ? 0.21 : 0.25
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.78, 0.22, 1)
            animator().setFrame(target, display: !RenderPerformance.preferLightweightBackdrop)
        }
    }

    func endEditingSession() {
        makeFirstResponder(nil)
        if isKeyWindow { resignKey() }
        allowKeyFocusTemporarily = false
    }

    public override var canBecomeKey: Bool {
        allowKeyFocusTemporarily
    }

    public override var canBecomeMain: Bool {
        false
    }
}
