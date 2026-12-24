import Foundation

/// Only the initial press can become a move or a wheel. Once a swipe starts,
/// waiting over a shortcut cannot turn that same gesture into a window drag.
package struct OrbGesture {
    package enum Phase { case pressing, choosing, moving }
    package enum Outcome: Equatable { case dictate, shortcut(OrbShortcut), place(CGPoint), cancel }

    let start: CGPoint
    let timestamp: TimeInterval
    let moveDelay: TimeInterval
    let layout: OrbWheelLayout
    package private(set) var phase: Phase = .pressing
    package private(set) var selectedItem: OrbWheelLayout.Item?
    package var selected: OrbShortcut? { selectedItem?.shortcut }
    private(set) var proposedCenter: CGPoint?

    package init(start: CGPoint, timestamp: TimeInterval, moveDelay: TimeInterval, layout: OrbWheelLayout) {
        self.start = start
        self.timestamp = timestamp
        self.moveDelay = moveDelay
        self.layout = layout
    }

    package mutating func update(at point: CGPoint, timestamp now: TimeInterval) {
        let dx = point.x - start.x
        let dy = point.y - start.y
        let moved = hypot(dx, dy) >= 9
        if phase == .pressing {
            if now >= timestamp + moveDelay {
                phase = .moving
            } else if moved {
                phase = .choosing
            }
        }
        switch phase {
        case .pressing: break
        case .choosing: selectedItem = layout.selection(at: point, previous: selectedItem, start: start)
        case .moving:
            if moved || proposedCenter != nil {
                proposedCenter = CGPoint(x: layout.center.x + dx, y: layout.center.y + dy)
            }
        }
    }

    package mutating func finish(at point: CGPoint, timestamp: TimeInterval) -> Outcome {
        update(at: point, timestamp: timestamp)
        switch phase {
        case .pressing: return .dictate
        case .choosing: return selected.map(Outcome.shortcut) ?? .cancel
        case .moving: return proposedCenter.map(Outcome.place) ?? .cancel
        }
    }
}

/// Pair on the second touch-down. Waiting for touch-up would let the first
/// dictation start while the user is still holding or swiping the second time.
package struct OrbTapSequence {
    package enum Press { case first, second, overdue }
    package enum Action: Equatable {
        case wait(TimeInterval), dictate, doubleTap(OrbDoubleTap), ignore
    }
    private var pending: (deadline: TimeInterval, configuration: OrbDoubleTap)?
    private var second: OrbDoubleTap?

    package init() {}

    package mutating func begin(at time: TimeInterval) -> Press {
        guard let pending else { return .first }
        self.pending = nil
        guard time <= pending.deadline else { return .overdue }
        second = pending.configuration
        return .second
    }

    package mutating func end(isTap: Bool, at time: TimeInterval, configuration: OrbDoubleTap) -> Action {
        defer { second = nil }
        guard isTap else { return .ignore }
        if let second { return .doubleTap(second) }
        guard configuration.enabled else { return .dictate }
        pending = (time + configuration.interval, configuration)
        return .wait(configuration.interval)
    }

    package mutating func expire() -> Bool {
        guard pending != nil else { return false }
        pending = nil
        return true
    }

    package mutating func cancel() {
        pending = nil
        second = nil
    }
}
