import AppKit
import SwiftUI

struct OrbShortcutLabel: View {
    let shortcut: OrbShortcut
    let diameter: CGFloat
    var labelWidth: CGFloat? = nil

    var body: some View {
        VStack(spacing: diameter * 0.045) {
            Group {
                if case .application(let app) = shortcut, let icon = app.icon {
                    Image(nsImage: icon)
                        .resizable().scaledToFit()
                        .grayscale(1)
                        .shadow(color: .black.opacity(0.18), radius: 1.1, y: 0.6)
                        .frame(width: diameter * 0.43, height: diameter * 0.43)
                } else {
                    Image(systemName: shortcut.symbol)
                        .font(.system(size: diameter * 0.285, weight: .medium))
                }
            }
            .frame(height: diameter * 0.385)
            Text(shortcut.title)
                .font(.system(size: max(10, diameter * 0.19), weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .truncationMode(.middle)
        }
        .frame(width: labelWidth ?? diameter, height: diameter)
        .accessibilityLabel(shortcut.title)
    }
}

/// Stroked arcs give the edge and corner layouts the same rounded ends
/// and thickness as the full annulus. Angles increase clockwise from up.
private struct WheelBand: Shape {
    let hub: CGPoint
    var radius: CGFloat
    var start: CGFloat
    var sweep: CGFloat
    var width: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(radius, start), .init(sweep, width)) }
        set {
            (radius, start) = (newValue.first.first, newValue.first.second)
            (sweep, width) = (newValue.second.first, newValue.second.second)
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if sweep >= 2 * .pi - 0.001 {
            path.addEllipse(in: CGRect(x: hub.x - radius, y: hub.y - radius, width: radius * 2, height: radius * 2))
        } else {
            path.addArc(center: hub, radius: radius, startAngle: .radians(start - .pi / 2),
                        endAngle: .radians(start + sweep - .pi / 2), clockwise: false)
        }
        return path.strokedPath(StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
}

private struct GlassBand: View {
    let band: WheelBand
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        Group {
            if opaque {
                band.fill(Color(nsColor: .windowBackgroundColor))
            } else if RenderPerformance.preferLightweightBackdrop {
                band.fill(Color(nsColor: .windowBackgroundColor).opacity(scheme == .dark ? 0.88 : 0.92))
            } else if #available(macOS 26.0, *) {
                band.fill(scheme == .dark ? Color.black.opacity(0.28) : .white.opacity(0.17))
                    .glassEffect(.regular, in: band)
            } else {
                band.fill(.regularMaterial)
            }
        }
        .overlay {
            if !opaque && !RenderPerformance.preferLightweightBackdrop {
                band.fill(LinearGradient(colors: [.white.opacity(0.12), .clear, .black.opacity(0.065)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            band.stroke(LinearGradient(colors: [.white.opacity(0.72), .white.opacity(0.18), .white.opacity(0.42)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        }
        .shadow(color: .black.opacity(RenderPerformance.preferLightweightBackdrop ? 0.08 : 0.15),
                radius: RenderPerformance.preferLightweightBackdrop ? 2 : 5, y: 1.5)
    }
}

private struct Bearing: Shape {
    let hub: CGPoint
    var angle: CGFloat
    let near: CGFloat
    let far: CGFloat

    var animatableData: CGFloat {
        get { angle }
        set { angle = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard far > near else { return path }
        path.move(to: CGPoint(x: hub.x + near * sin(angle), y: hub.y - near * cos(angle)))
        path.addLine(to: CGPoint(x: hub.x + far * sin(angle), y: hub.y - far * cos(angle)))
        return path
    }
}

/// A separate click-through window leaves the touch on its original window.
struct OrbWheelView: View {
    let layout: OrbWheelLayout
    let feedback: OrbFeedback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var revealed = false
    @ViewState private var angle: CGFloat = 0
    @ViewState private var radius: CGFloat = 0

    @MainActor private static var sharedPanel: NonActivatingPanel?
    @MainActor private static var dismissGeneration: UInt64 = 0

    static func present(_ layout: OrbWheelLayout, feedback: OrbFeedback, above orb: NSWindow) -> NonActivatingPanel {
        dismissGeneration &+= 1
        let panel = sharedPanel ?? {
            let created = NonActivatingPanel(contentRect: layout.frame, useShadow: false)
            created.ignoresMouseEvents = true
            created.becomesKeyOnlyIfNeeded = false
            created.animationBehavior = .none
            created.isReleasedWhenClosed = false
            sharedPanel = created
            return created
        }()
        panel.alphaValue = 1
        panel.appearance = orb.appearance
        let host = NSHostingView(rootView: OrbWheelView(layout: layout, feedback: feedback))
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(layout.frame, display: true)
        panel.order(.above, relativeTo: orb.windowNumber)
        return panel
    }

    static func dismiss(_ panel: NSPanel) {
        dismissGeneration &+= 1
        let generation = dismissGeneration
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            panel.animator().alphaValue = 0
        } completionHandler: {
            Task { @MainActor in
                guard generation == dismissGeneration else { return }
                panel.orderOut(nil)
            }
        }
    }

    private func local(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - layout.frame.minX, y: layout.frame.maxY - point.y)
    }

    private var hub: CGPoint { local(layout.center) }
    private var pivot: UnitPoint {
        UnitPoint(x: hub.x / layout.frame.width, y: hub.y / layout.frame.height)
    }
    private var rings: [OrbRing] { layout.outerRadius == nil ? [.inner] : [.inner, .outer] }

    private func ringRadius(_ ring: OrbRing) -> CGFloat {
        ring == .inner ? layout.innerRadius : layout.lastRadius
    }

    private func scale(_ ring: OrbRing) -> CGFloat {
        revealed || reduceMotion ? 1 : (ring == .inner ? 0.64 : 0.56)
    }

    private func revealAnimation(_ ring: OrbRing) -> Animation? {
        guard !reduceMotion else { return nil }
        if !revealed { return .easeIn(duration: 0.16) }
        return .spring(duration: ring == .inner ? 0.23 : 0.29, bounce: 0.12)
            .delay(ring == .inner ? 0 : 0.028)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(rings) { ring in
                track(ring)
                    .scaleEffect(scale(ring), anchor: pivot)
                    .opacity(revealed ? 1 : 0)
                    .animation(revealAnimation(ring), value: revealed)
            }
            if feedback.selection != nil {
                lens
                    .scaleEffect(scale(feedback.selection?.ring ?? .inner), anchor: pivot)
                    .opacity(revealed ? 1 : 0)
                    .animation(revealAnimation(feedback.selection?.ring ?? .inner), value: revealed)
                    .transition(.opacity)
            }
            ForEach(rings) { ring in
                labels(ring)
                    .scaleEffect(scale(ring), anchor: pivot)
                    .opacity(revealed ? 1 : 0)
                    .animation(revealAnimation(ring), value: revealed)
            }
        }
        .frame(width: layout.frame.width, height: layout.frame.height)
        .environment(\.appearsActive, true)
        .symbolRenderingMode(.monochrome)
        .onAppear {
            follow(feedback.selection, animated: false)
            revealed = true
        }
        .onChange(of: feedback.selection) { old, new in
            follow(new, animated: old != nil)
        }
        .onChange(of: feedback.phase) { _, phase in
            if phase != .choosing { revealed = false }
        }
    }

    private func track(_ ring: OrbRing) -> some View {
        let r = ringRadius(ring)
        let band = WheelBand(hub: hub, radius: r, start: layout.startAngle,
                             sweep: layout.fullCircle ? 2 * .pi : 7 * layout.step, width: layout.bandWidth(for: ring))
        return ZStack {
            GlassBand(band: band)
            Path { path in
                for i in 0..<(layout.fullCircle ? 8 : 7) {
                    let a = layout.startAngle + layout.step * (CGFloat(i) + 0.5)
                    let half = layout.diameter(for: ring) * 0.105
                    path.move(to: CGPoint(x: hub.x + sin(a) * (r - half), y: hub.y - cos(a) * (r - half)))
                    path.addLine(to: CGPoint(x: hub.x + sin(a) * (r + half), y: hub.y - cos(a) * (r + half)))
                }
            }
            .stroke(.primary.opacity(0.17), style: StrokeStyle(lineWidth: 1, lineCap: .round))
        }
        .frame(width: layout.frame.width, height: layout.frame.height)
    }

    private var lens: some View {
        let width = layout.diameter(for: feedback.selection?.ring ?? .inner) * 0.97
        let span = max(0.012, layout.step - (width + 12 * layout.unit) / max(1, radius))
        let band = WheelBand(hub: hub, radius: radius, start: angle - span / 2, sweep: span, width: width)
        return ZStack {
            Bearing(hub: hub, angle: angle, near: layout.hubRadius + 6,
                    far: layout.innerRadius - layout.bandWidth(for: .inner) / 2 - 6)
                .stroke(.primary.opacity(0.8), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .shadow(color: .black.opacity(0.16), radius: 1)
            band.fill(LinearGradient(colors: [.primary, .primary.opacity(0.86)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(band.stroke(.white.opacity(0.42), lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
        }
    }

    private func labels(_ ring: OrbRing) -> some View {
        let r = ringRadius(ring)
        let labelWidth = min(layout.diameter(for: ring) * 1.44, 2 * r * sin(layout.step / 2) - 7)
        return ZStack(alignment: .topLeading) {
            ForEach(layout.items.filter { $0.ring == ring }) { item in
                let active = item.id == feedback.selection?.id
                OrbShortcutLabel(shortcut: item.shortcut, diameter: layout.diameter(for: ring), labelWidth: labelWidth)
                    .foregroundStyle(active ? Color(nsColor: .windowBackgroundColor) : Color.primary)
                    .opacity(active || feedback.selection == nil || feedback.selection?.ring == ring ? 1 : 0.72)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: feedback.selection?.id)
                    .position(local(item.point))
            }
        }
        .frame(width: layout.frame.width, height: layout.frame.height, alignment: .topLeading)
    }

    private func follow(_ item: OrbWheelLayout.Item?, animated: Bool) {
        guard let item else { return }
        let target = item.angle - angle
        // Cross north via the short arc, including the wrap from slot 7 to 0.
        let change = atan2(sin(target), cos(target))
        withAnimation(animated && !reduceMotion ? .spring(duration: 0.17, bounce: 0.05) : nil) {
            angle += change
            radius = ringRadius(item.ring)
        }
    }
}
