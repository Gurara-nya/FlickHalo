import AppKit
import SwiftUI

/// The same feedback is used for the non-interactive overlay and Settings.
struct OrbDoubleTapFeedback: View {
    let effect: OrbDoubleTap.Effect
    let diameter: CGFloat
    @ViewState private var animate = false
    @ViewState private var fade = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if !reduceMotion {
                switch effect {
                case .ripple:
                    ForEach(0..<2, id: \.self) { index in
                        Circle()
                            .stroke(.primary.opacity(0.78), lineWidth: 1.8)
                            .frame(width: diameter, height: diameter)
                            .shadow(color: .black.opacity(0.2), radius: 2)
                            .scaleEffect(animate ? 1.95 : 0.76)
                            .opacity(animate ? 0 : 1)
                            .animation(.easeOut(duration: 0.36).delay(0.07 * Double(index)), value: animate)
                    }
                case .bounce:
                    Circle()
                        .fill(.primary.opacity(0.14))
                        .overlay(Circle().strokeBorder(.primary.opacity(0.85), lineWidth: 2))
                        .frame(width: diameter, height: diameter)
                        .scaleEffect(animate ? 1.12 : 0.65)
                        .animation(.spring(duration: 0.35, bounce: 0.52), value: animate)
                        .opacity(fade ? 0 : 1)
                        .animation(.easeOut(duration: 0.17).delay(0.21), value: fade)
                case .none: EmptyView()
                }
            }
        }
        .onAppear { animate = true; fade = true }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func play(_ effect: OrbDoubleTap.Effect, over window: NSWindow) {
        guard effect != .none, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let diameter = window.frame.width - 8
        let bounds = window.frame.insetBy(dx: -diameter, dy: -diameter)
        let overlay = NonActivatingPanel(contentRect: bounds, useShadow: false)
        overlay.ignoresMouseEvents = true
        overlay.becomesKeyOnlyIfNeeded = false
        overlay.animationBehavior = .none
        overlay.appearance = window.appearance
        let host = NSHostingView(rootView: ZStack {
            OrbDoubleTapFeedback(effect: effect, diameter: diameter)
        }.frame(width: bounds.width, height: bounds.height))
        host.sizingOptions = []
        overlay.contentView = host
        overlay.order(.above, relativeTo: window.windowNumber)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(480))
            overlay.orderOut(nil)
        }
    }
}
