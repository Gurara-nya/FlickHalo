import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class OrbFeedback {
    var phase: OrbGesture.Phase?
    var selection: OrbWheelLayout.Item?
    var limitProgress: CGFloat = 0

    func track(_ gesture: OrbGesture, point: CGPoint) {
        if selection?.id != gesture.selectedItem?.id { selection = gesture.selectedItem }
        let layout = gesture.layout
        let distance = hypot(point.x - layout.center.x, point.y - layout.center.y)
        let remaining = layout.cancelRadius - distance
        let warning = min(1, max(0, 1 - remaining / (layout.diameter(for: layout.outerRadius == nil ? .inner : .outer) * 0.76)))
        if warning == 0 || warning == 1 || abs(limitProgress - warning) >= 0.012 {
            if limitProgress != warning { limitProgress = warning }
        }
    }
}

struct IdleOrbView: View {
    let coordinator: AppCoordinator
    @ViewState private var feedback = OrbFeedback()
    @ViewState private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var scale: CGFloat { coordinator.settings.touchScaleMode.factor }
    private var delay: Double { coordinator.settings.orbMoveDelay }
    private var gestureHelp: String {
        let pair = coordinator.settings.orbWheel.doubleTap
        return pair.enabled ? "轻点听写，双击\(pair.shortcut.title)，滑动选择指令，长按移动"
                            : "轻点听写，滑动选择指令，长按移动"
    }
    private var empty: Bool { coordinator.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ZStack {
            switch feedback.phase {
            case .choosing:
                if let item = feedback.selection {
                    VStack(spacing: 2) {
                        Text(item.ring.title)
                            .font(.system(size: 9 * scale, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(item.shortcut.title)
                            .font(.system(size: 12.5 * scale, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.68)
                            .frame(width: 46 * scale)
                    }
                    .id(item.id)
                    .transition(.opacity)
                } else {
                    VStack(spacing: 2) {
                        Image(systemName: "xmark").font(.system(size: 16 * scale, weight: .medium))
                        Text(feedback.limitProgress >= 1 ? "超出范围" : "取消")
                            .font(.system(size: 10 * scale, weight: .medium))
                    }
                }
                if feedback.limitProgress > 0 {
                    Circle().trim(from: 0, to: feedback.limitProgress)
                        .stroke(.primary.opacity(0.86), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90)).padding(3)
                }
            case .moving:
                Circle().strokeBorder(.primary.opacity(0.8), lineWidth: 2).padding(2)
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                    .font(.system(size: 20 * scale, weight: .semibold))
                    .transition(.scale.combined(with: .opacity))
            case .pressing, nil:
                Image(systemName: empty ? "waveform" : "waveform.badge.plus")
                    .font(.system(size: 23 * scale, weight: .semibold))
                    .offset(x: -1, y: -2)
                    .scaleEffect(reduceMotion ? 1 : feedback.phase == .pressing ? 0.9 : hovering ? 1.08 : 1)
                if feedback.phase == .pressing {
                    HoldProgress(duration: delay).padding(3)
                } else if let icon = coordinator.focusMonitor.targetApp?.icon {
                    Image(nsImage: icon).resizable().scaledToFit().grayscale(1)
                        .frame(width: 14 * scale, height: 14 * scale)
                        .padding(3 * scale)
                        .background(.regularMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(.primary.opacity(0.11)))
                        .offset(x: 14 * scale, y: 14 * scale)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : FlickHaloMotion.press, value: feedback.phase)
        .animation(reduceMotion ? nil : FlickHaloMotion.press, value: hovering)
        .overlay { OrbTrackingSurface(coordinator: coordinator, feedback: feedback) }
        .onHover { hovering = $0 }
        .help(gestureHelp)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(empty ? "开始听写" : "继续听写")
        .accessibilityHint(gestureHelp)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { coordinator.startOrbDictation() }
        .accessibilityActions {
            if coordinator.settings.orbWheel.doubleTap.enabled {
                let shortcut = coordinator.settings.orbWheel.doubleTap.shortcut
                Button("双击，\(shortcut.title)") {
                    coordinator.runOrbShortcut(shortcut, targetPID: coordinator.focusMonitor.targetApp?.pid)
                }
            }
            ForEach(coordinator.settings.orbWheel.activeSlots, id: \.self) { slot in
                let shortcut = coordinator.settings.orbWheel.shortcuts[slot]
                Button("\(OrbRing.containing(slot).title) \(shortcut.title)") {
                    coordinator.runOrbShortcut(shortcut, targetPID: coordinator.focusMonitor.targetApp?.pid)
                }
            }
        }
    }
}

private struct HoldProgress: View {
    let duration: Double
    @ViewState private var filled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle().trim(from: 0, to: filled ? 1 : 0)
            .stroke(.primary.opacity(reduceMotion ? 0.25 : 0.7), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .onAppear {
                withAnimation(reduceMotion ? nil : .linear(duration: duration)) { filled = true }
            }
    }
}

/// AppKit delivers dragged/up events to the original view even after the
/// contact leaves the orb. Nothing else takes focus or starts tracking it.
private struct OrbTrackingSurface: NSViewRepresentable {
    let coordinator: AppCoordinator
    let feedback: OrbFeedback

    func makeNSView(context: Context) -> OrbTrackingView {
        OrbTrackingView(coordinator: coordinator, feedback: feedback)
    }

    func updateNSView(_ view: OrbTrackingView, context: Context) {}

    static func dismantleNSView(_ view: OrbTrackingView, coordinator: ()) {
        view.interrupt()
    }
}

@MainActor
private final class OrbTrackingView: NSView {
    private let coordinator: AppCoordinator
    private let feedback: OrbFeedback
    private var gesture: OrbGesture?
    private var holdTask: Task<Void, Never>?
    private var singleTapTask: Task<Void, Never>?
    private var taps = OrbTapSequence()
    private var firstTargetPID: pid_t?
    private var wheel: NonActivatingPanel?
    private var targetPID: pid_t?
    private var activeDirectTouch: TouchIdentityKey?
    private var lastDirectTouchEnd: CFTimeInterval = 0

    init(coordinator: AppCoordinator, feedback: OrbFeedback) {
        self.coordinator = coordinator
        self.feedback = feedback
        super.init(frame: .zero)
        allowedTouchTypes = [.direct]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if activeDirectTouch != nil || CACurrentMediaTime() - lastDirectTouchEnd < 0.08 { return }
        guard let window else { return }
        beginTracking(at: window.convertPoint(toScreen: event.locationInWindow), timestamp: event.timestamp)
    }

    override func mouseDragged(with event: NSEvent) {
        if activeDirectTouch != nil || CACurrentMediaTime() - lastDirectTouchEnd < 0.08 { return }
        guard let window else { return }
        moveTracking(to: window.convertPoint(toScreen: event.locationInWindow), timestamp: event.timestamp)
    }

    override func mouseUp(with event: NSEvent) {
        if activeDirectTouch != nil || CACurrentMediaTime() - lastDirectTouchEnd < 0.08 { return }
        guard let window else { return }
        endTracking(at: window.convertPoint(toScreen: event.locationInWindow), timestamp: event.timestamp)
    }

    // Handle native direct touchscreen touches immediately without AppKit gesture-recognizer delay.
    override func touchesBegan(with event: NSEvent) {
        guard let window else { return }
        for touch in event.touches(matching: .began, in: self) where touch.type == .direct {
            guard activeDirectTouch == nil else { continue }
            activeDirectTouch = TouchIdentityKey(touch.identity)
            let point = window.convertPoint(toScreen: convert(touch.location(in: self), to: nil))
            beginTracking(at: point, timestamp: event.timestamp)
            break
        }
    }

    override func touchesMoved(with event: NSEvent) {
        guard let window, let activeID = activeDirectTouch else { return }
        for touch in event.touches(matching: .moved, in: self) where TouchIdentityKey(touch.identity) == activeID {
            let point = window.convertPoint(toScreen: convert(touch.location(in: self), to: nil))
            moveTracking(to: point, timestamp: event.timestamp)
            break
        }
    }

    override func touchesEnded(with event: NSEvent) {
        guard let window else { activeDirectTouch = nil; return }
        if let activeID = activeDirectTouch,
           let touch = event.touches(matching: [.ended, .cancelled], in: self).first(where: { TouchIdentityKey($0.identity) == activeID }) {
            activeDirectTouch = nil
            lastDirectTouchEnd = CACurrentMediaTime()
            if touch.phase == .cancelled {
                interrupt()
            } else {
                let point = window.convertPoint(toScreen: convert(touch.location(in: self), to: nil))
                endTracking(at: point, timestamp: event.timestamp)
            }
        } else if event.touches(matching: .touching, in: self).isEmpty {
            activeDirectTouch = nil
            lastDirectTouchEnd = CACurrentMediaTime()
        }
    }

    override func touchesCancelled(with event: NSEvent) {
        activeDirectTouch = nil
        lastDirectTouchEnd = CACurrentMediaTime()
        interrupt()
    }

    private func beginTracking(at point: CGPoint, timestamp: TimeInterval) {
        guard let window, let screen = window.screen, coordinator.visualState == .idleOrb else { return }
        if gesture != nil { interrupt() }
        singleTapTask?.cancel()
        singleTapTask = nil
        if taps.begin(at: timestamp) == .overdue {
            firstTargetPID = nil
            coordinator.startOrbDictation()
            return
        }
        let settings = coordinator.settings
        let layout = OrbWheelLayout(center: window.frame.center, visibleFrame: screen.visibleFrame,
                                    scale: settings.touchScaleMode.factor, configuration: settings.orbWheel)
        let delay = settings.orbMoveDelay
        gesture = OrbGesture(start: point, timestamp: timestamp, moveDelay: delay, layout: layout)
        feedback.phase = .pressing
        coordinator.focusMonitor.refreshCurrentFrontmost()
        targetPID = coordinator.focusMonitor.targetApp?.pid

        holdTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, let current = self.gesture, current.phase == .pressing else { return }
            self.gesture?.update(at: current.start, timestamp: current.timestamp + delay)
            self.feedback.phase = .moving
        }
    }

    private func moveTracking(to point: CGPoint, timestamp: TimeInterval) {
        guard let window, var current = gesture else { return }
        guard coordinator.visualState == .idleOrb else { interrupt(); return }
        current.update(at: point, timestamp: timestamp)
        gesture = current
        if current.phase != .pressing { holdTask?.cancel() }
        if feedback.phase != current.phase { feedback.phase = current.phase }

        switch current.phase {
        case .pressing: break
        case .moving:
            if let point = current.proposedCenter { coordinator.placeOrb(at: point, commit: false) }
        case .choosing:
            feedback.track(current, point: point)
            if wheel == nil {
                wheel = OrbWheelView.present(current.layout, feedback: feedback, above: window)
            }
        }
    }

    private func endTracking(at point: CGPoint, timestamp: TimeInterval) {
        guard let window, var current = gesture else { return }
        let outcome = current.finish(at: point, timestamp: timestamp)
        let pid = targetPID
        reset()
        guard coordinator.visualState == .idleOrb else { interrupt(); return }

        let tap = taps.end(isTap: outcome == .dictate, at: timestamp,
                           configuration: coordinator.settings.orbWheel.doubleTap)
        switch tap {
        case .wait(let interval):
            firstTargetPID = pid
            singleTapTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self, self.taps.expire() else { return }
                self.firstTargetPID = nil
                self.singleTapTask = nil
                guard self.window?.isVisible == true else { return }
                self.coordinator.startOrbDictation()
            }
        case .doubleTap(let pair):
            OrbDoubleTapFeedback.play(pair.effect, over: window)
            coordinator.runOrbShortcut(pair.shortcut, targetPID: firstTargetPID)
            firstTargetPID = nil
        case .dictate: coordinator.startOrbDictation()
        case .ignore:
            firstTargetPID = nil
            switch outcome {
            case .place(let center): coordinator.placeOrb(at: center, commit: true)
            case .shortcut(let shortcut): coordinator.runOrbShortcut(shortcut, targetPID: pid)
            case .cancel, .dictate: break
            }
        }
    }

    override func cancelOperation(_ sender: Any?) { interrupt() }

    func interrupt() {
        activeDirectTouch = nil
        singleTapTask?.cancel()
        singleTapTask = nil
        firstTargetPID = nil
        taps.cancel()
        guard let active = gesture else { return }
        if active.proposedCenter != nil && coordinator.visualState == .idleOrb {
            coordinator.placeOrb(at: active.layout.center, commit: false)
        }
        reset()
    }

    private func reset() {
        holdTask?.cancel()
        holdTask = nil
        gesture = nil
        targetPID = nil
        feedback.phase = nil
        feedback.selection = nil
        feedback.limitProgress = 0
        if let wheel {
            OrbWheelView.dismiss(wheel)
            self.wheel = nil
        }
    }
}
