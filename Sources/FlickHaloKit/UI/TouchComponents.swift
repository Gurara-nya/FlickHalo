import AppKit
import SwiftUI

/// The envelope gives the silent mark a recognizable silhouette. Live bars use
/// measured levels only and settle back to dots when the input goes quiet.
struct WaveformView: View {
    var levels: [CGFloat] = []
    var height: CGFloat = 50
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var appeared = false

    var body: some View {
        let idle = levels.isEmpty
        let count = idle ? 41 : levels.count
        HStack(spacing: idle ? 3.5 : 3) {
            ForEach(0..<count, id: \.self) { index in
                let position = CGFloat(index) / CGFloat(count - 1)
                let distance = abs(position - 0.5) * 2
                let envelope = exp(-5.4 * distance * distance)
                let pulse = 0.17 + 0.83 * pow(cos((position - 0.5) * 24), 2)
                let amplitude = idle ? pulse * envelope : levels[index]
                Capsule()
                    .fill(Color(nsColor: .labelColor).opacity(idle ? 0.18 + 0.77 * envelope : 0.42 + position * 0.56))
                    .frame(width: idle ? 3.5 : 3, height: max(3.5, (!appeared && idle && !reduceMotion ? 0 : amplitude * height)))
                    .animation(reduceMotion || !idle ? nil : .spring(duration: 0.50, bounce: 0.23).delay(distance * 0.09), value: appeared)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.11), value: amplitude)
            }
        }
        .frame(height: height)
        .onAppear { appeared = true }
        .accessibilityHidden(true)
    }
}

@MainActor
private final class RepeatPressState: ObservableObject {
    @Published var isPressed: Bool = false
    var repeatTask: Task<Void, Never>?

    deinit {
        repeatTask?.cancel()
    }
}

/// Touch-optimized key button supporting BOTH single-tap execution AND finger-hold auto-repeat
/// (essential for Backspace and Arrow keys on a touchscreen without a physical keyboard!).
public struct RepeatableTouchKeyButton: View {
    public let label: String
    public let subtitle: String?
    public let systemImage: String?
    public let minHeight: CGFloat
    public let repeatable: Bool
    public let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var pressState = RepeatPressState()

    public init(
        label: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        minHeight: CGFloat = 42,
        repeatable: Bool = false,
        action: @escaping () -> Void
    ) {
        self.label = label
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.minHeight = minHeight
        self.repeatable = repeatable
        self.action = action
    }

    public var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                }
                if !label.isEmpty {
                    Text(label)
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Color.secondaryInk)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: subtitle == nil && systemImage != nil ? minHeight : .infinity)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(pressState.isPressed ? Color.primary.opacity(0.18) : Color.primary.opacity(0.055))
        )
        .scaleEffect(pressState.isPressed && !reduceMotion ? 0.96 : 1.0)
        .animation(reduceMotion ? nil : FlickHaloMotion.press, value: pressState.isPressed)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !pressState.isPressed else { return }
                    pressState.isPressed = true
                    action()
                    if repeatable {
                        pressState.repeatTask?.cancel()
                        let holder = pressState
                        pressState.repeatTask = TouchRepeat.start {
                            if holder.isPressed { action() }
                        }
                    }
                }
                .onEnded { _ in
                    pressState.isPressed = false
                    pressState.repeatTask?.cancel()
                    pressState.repeatTask = nil
                }
        )
        .onDisappear {
            pressState.isPressed = false
            pressState.repeatTask?.cancel()
            pressState.repeatTask = nil
        }
    }
}

@MainActor
private final class DragTrackingState: ObservableObject {
    var lastScreenPoint: CGPoint?
    var totalTravel: CGFloat = 0
}

/// The same gesture owns the entire press, including the interval during
/// which macOS may be asking for permission or starting the microphone.
struct VoiceButton: View {
    let coordinator: AppCoordinator
    let purpose: RecordingPurpose
    let title: String
    let symbol: String
    var prominent = false
    var height: CGFloat = 42
    @ViewState private var startInstant: ContinuousClock.Instant?
    @ViewState private var startedHere = false
    @ViewState private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    private var active: Bool { coordinator.speechPurpose == purpose }
    private var available: Bool {
        enabled && (!coordinator.isSpeechBusy || active) && !coordinator.isFinalizingSpeech
            && !coordinator.isInjecting && !coordinator.isLLMStreaming
    }

    var body: some View {
        let down = startInstant != nil
        let filled = prominent || active
        let waiting = active && coordinator.speechPhase != .recording
        HStack(spacing: 7) {
            if waiting {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: active ? "stop.fill" : symbol)
                    .font(.system(size: height > 40 ? 16 : 13, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
            }
            Text(waiting ? (coordinator.isFinalizingSpeech ? "转写中" : "准备中") : (active ? "完成" : title))
                .font(.system(size: height > 40 ? 14 : 13, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(filled ? Color(nsColor: .windowBackgroundColor) : .primary)
        .frame(maxWidth: .infinity, minHeight: height)
        .background {
            Capsule().fill(Color.primary.opacity(filled ? (down ? 0.84 : 1) : (down ? 0.2 : (hovering ? 0.14 : 0.08))))
        }
        .opacity(available || active ? 1 : 0.38)
        .scaleEffect(reduceMotion ? 1 : (down ? 0.96 : (hovering && available ? 1.018 : 1)))
        .animation(reduceMotion ? nil : FlickHaloMotion.press, value: down)
        .animation(reduceMotion ? nil : FlickHaloMotion.press, value: hovering)
        .animation(FlickHaloMotion.fade, value: active)
        .contentShape(Capsule())
        .onHover { hovering = $0 }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard startInstant == nil, available else { return }
                startInstant = .now
                startedHere = !active
                coordinator.toggleRecording(for: purpose)
            }
            .onEnded { _ in
                defer { startInstant = nil; startedHere = false }
                guard startedHere, let startInstant, startInstant.duration(to: .now) >= .milliseconds(420) else { return }
                Task {
                    guard coordinator.speechPurpose == purpose else { return }
                    await coordinator.stopRecordingAndProcess()
                }
            })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            if available { coordinator.toggleRecording(for: purpose) }
        }
        .help(active ? "结束录音" : "轻点开始或按住说话，松开结束")
    }
}

/// The expanded panel can still be moved immediately by its header.
public struct ScreenDragHandle<Content: View>: View {
    public let onMoveDelta: (CGFloat, CGFloat) -> Void
    public let onDragEnd: () -> Void
    @ViewBuilder public let content: () -> Content

    @StateObject private var dragState = DragTrackingState()

    public init(
        onMoveDelta: @escaping (CGFloat, CGFloat) -> Void,
        onDragEnd: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.onMoveDelta = onMoveDelta
        self.onDragEnd = onDragEnd
        self.content = content
    }

    public var body: some View {
        content()
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        let current = NSEvent.mouseLocation
                        if let last = dragState.lastScreenPoint {
                            let dx = current.x - last.x
                            let dy = current.y - last.y
                            dragState.totalTravel += hypot(dx, dy)
                            if dragState.totalTravel > 4 {
                                onMoveDelta(dx, dy)
                            }
                        }
                        dragState.lastScreenPoint = current
                    }
                    .onEnded { _ in
                        let moved = dragState.totalTravel > 4
                        dragState.lastScreenPoint = nil
                        dragState.totalTravel = 0
                        if moved { onDragEnd() }
                    }
            )
    }
}

@MainActor
enum TouchRepeat {
    static func start(_ action: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            var step = 0
            while !Task.isCancelled {
                action()
                step += 1
                try? await Task.sleep(for: .milliseconds(max(40, 85 - step * 3)))
            }
        }
    }
}
