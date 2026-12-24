import AppKit
import SwiftUI

/// This miniature uses the shipping wheel, including its sector selection
/// and directional detents. Points on the preview never dispatch a command.
struct OrbSizingPreview: View {
    let configuration: OrbWheelConfiguration
    let scale: CGFloat
    @ViewState private var feedback = OrbFeedback()
    @ViewState private var sample: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var layout: OrbWheelLayout {
        OrbWheelLayout(center: .zero, visibleFrame: CGRect(x: -600, y: -600, width: 1200, height: 1200),
                       scale: scale, configuration: configuration)
    }

    var body: some View {
        let wheel = layout
        // Keep changes visible even at the largest radius. The preview's
        // scale decreases gradually instead of always fitting the outer edge.
        let outer = configuration.sizing.outerRadius
        let zoom = (configuration.outerEnabled ? 0.53 + (280 - outer) * 0.0020 : 0.91) / scale
        let boundary = wheel.switchRadius * zoom
        VStack(spacing: 8) {
            ZStack {
                OrbWheelView(layout: wheel, feedback: feedback)
                    .frame(width: wheel.frame.width, height: wheel.frame.height)
                    .scaleEffect(zoom)
                    .frame(width: 354, height: 354)
                    .allowsHitTesting(false)
                if configuration.outerEnabled {
                    Circle().stroke(.primary.opacity(0.085), lineWidth: 2 * wheel.switchBuffer * zoom)
                        .frame(width: boundary * 2, height: boundary * 2)
                    Circle()
                        .stroke(.primary.opacity(0.60), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .frame(width: boundary * 2, height: boundary * 2)
                    Circle().fill(.primary)
                        .frame(width: 7, height: 7)
                        .offset(y: -boundary)
                }
                Image(systemName: "waveform")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 56 * scale * zoom, height: 56 * scale * zoom)
                    .modifier(FloatingGlass(radius: 28 * scale * zoom))
                if let sample {
                    Circle().fill(.primary.opacity(0.75))
                        .overlay(Circle().strokeBorder(.background, lineWidth: 2))
                        .frame(width: 14, height: 14)
                        .offset(x: sample.x * zoom, y: -sample.y * zoom)
                }
            }
            .frame(width: 354, height: 354)
            .clipped()
            .overlay {
                OrbPreviewPad { offset in
                    sample = offset.map { CGPoint(x: $0.x / zoom, y: $0.y / zoom) }
                    feedback.selection = sample.flatMap {
                        wheel.selection(at: $0, previous: feedback.selection)
                    }
                }
            }
            .onChange(of: configuration) { sample = nil; feedback.selection = nil }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.outerEnabled)
            if let sample {
                let distance = Int(hypot(sample.x, sample.y).rounded())
                let info = feedback.selection.map { "\($0.ring.title) · \($0.shortcut.title)" } ?? "取消"
                Text("\(distance) pt  ·  \(info)").monospacedDigit().lineLimit(1)
            } else {
                Text("在预览中滑动试选，不会执行指令。")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }
}

private struct OrbPreviewPad: NSViewRepresentable {
    let track: (CGPoint?) -> Void

    final class Pad: NSView {
        var track: ((CGPoint?) -> Void)?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { mouseDragged(with: event) }
        override func mouseDragged(with event: NSEvent) {
            let location = convert(event.locationInWindow, from: nil)
            track?(CGPoint(x: location.x - bounds.midX, y: location.y - bounds.midY))
        }
        override func mouseUp(with event: NSEvent) { track?(nil) }
        override func cancelOperation(_ sender: Any?) { track?(nil) }
    }

    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ view: Pad, context: Context) { view.track = track }
}

struct OrbSizingControls: View {
    @Binding var wheel: OrbWheelConfiguration
    let scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            row(.innerRadius)
            row(.outerRadius).disabled(!wheel.outerEnabled)
            row(.switchDistance).disabled(!wheel.outerEnabled)
            Divider()
            row(.innerButton)
            row(.outerButton).disabled(!wheel.outerEnabled)
            Spacer(minLength: 0)
            Text(wheel.outerEnabled
                 ? "虚线标出从球心量起的切换位置。向外、向内各留约 \(Int((5 * scale).rounded())) pt 防抖。贴边时自动适配。"
                 : "开启外圈即可调整外圈尺寸和切换距离。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ metric: OrbWheelSizing.Metric) -> some View {
        let limits = wheel.sizing.limits(metric)
        let range = (limits.lowerBound * scale).rounded()...(limits.upperBound * scale).rounded()
        let value = Binding<CGFloat>(
            get: { (wheel.sizing[metric] * scale).rounded() },
            set: { wheel.sizing[metric] = $0.rounded() / scale }
        )
        return VStack(spacing: 4) {
            HStack {
                Text(metric.title).fontWeight(.medium)
                Spacer()
                Text("\(Int(value.wrappedValue)) pt").monospacedDigit().foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Slider(value: value, in: range)
                    .accessibilityLabel(metric.title)
                    .accessibilityValue("\(Int(value.wrappedValue)) pt")
                Stepper(metric.title, value: value, in: range, step: 1).labelsHidden()
            }
        }
    }
}

struct OrbDoubleTapPreview: View {
    @Binding var doubleTap: OrbDoubleTap
    @ViewState private var previous: TimeInterval?
    @ViewState private var pulse = 0
    @ViewState private var previewed = false

    var body: some View {
        VStack(spacing: 19) {
            ZStack {
                Button(action: tap) {
                    Image(systemName: "waveform")
                        .font(.system(size: 28, weight: .medium))
                        .frame(width: 76, height: 76)
                        .modifier(FloatingGlass(radius: 38))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("双击预览")
                if pulse > 0 {
                    OrbDoubleTapFeedback(effect: doubleTap.effect, diameter: 76)
                        .id(pulse)
                }
            }
            .frame(width: 170, height: 146)
            Text(previewed ? "已识别双击 · \(doubleTap.shortcut.title)" : "双击上方按钮试用，不会执行动作。")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                .frame(height: 18)
            Divider()
            VStack(spacing: 6) {
                HStack {
                    Text("双击间隔")
                    Spacer()
                    Text("\(Int((doubleTap.interval * 1000).rounded())) 毫秒").monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: $doubleTap.interval, in: OrbDoubleTap.intervalRange, step: 0.02)
                    .accessibilityLabel("双击间隔")
            }
            Picker("反馈动效", selection: $doubleTap.effect) {
                ForEach(OrbDoubleTap.Effect.allCases) { style in Text(style.title).tag(style) }
            }
            .pickerStyle(.segmented)
            .onChange(of: doubleTap.effect) { pulse += 1 }
            Text(doubleTap.enabled
                 ? "单击会等到双击间隔结束后再听写。间隔越短，单击响应越快。"
                 : "双击已关闭，单击会立即开始听写。")
                .font(.callout).foregroundStyle(.secondary)
                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .disabled(!doubleTap.enabled)
        .opacity(doubleTap.enabled ? 1 : 0.65)
        .onChange(of: doubleTap) { previous = nil; previewed = false }
    }

    private func tap() {
        let now = ProcessInfo.processInfo.systemUptime
        if let previous, now - previous <= doubleTap.interval {
            self.previous = nil
            pulse += 1
            previewed = true
        } else {
            previous = now
            previewed = false
        }
    }
}
