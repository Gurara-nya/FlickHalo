import Foundation

/// One angular sector per direction, shared by the two rings. Coordinates
/// remain in AppKit screen space (Y up) until the overlay draws them.
package struct OrbWheelLayout {
    package struct Item: Identifiable, Equatable {
        package let id: Int
        package let shortcut: OrbShortcut
        package let point: CGPoint
        let angle: CGFloat
        package var ring: OrbRing { OrbRing.containing(id) }
    }

    package let center: CGPoint
    private let innerDiameter: CGFloat
    private let outerDiameter: CGFloat
    package let items: [Item]
    package let innerRadius: CGFloat
    package let outerRadius: CGFloat?
    package let hubRadius: CGFloat
    package let cancelRadius: CGFloat
    package let switchRadius: CGFloat
    let frame: CGRect
    let startAngle: CGFloat
    let step: CGFloat
    let unit: CGFloat
    package var switchBuffer: CGFloat { 5 * unit }
    var fullCircle: Bool { step == .pi / 4 }
    var lastRadius: CGFloat { outerRadius ?? innerRadius }
    package func diameter(for ring: OrbRing) -> CGFloat {
        ring == .inner ? innerDiameter : outerDiameter
    }

    func bandWidth(for ring: OrbRing) -> CGFloat { diameter(for: ring) * 1.14 }

    package init(center: CGPoint, visibleFrame screen: CGRect, scale: CGFloat,
                 configuration: OrbWheelConfiguration) {
        self.center = center
        let left = center.x - screen.minX
        let right = screen.maxX - center.x
        let down = center.y - screen.minY
        let up = screen.maxY - center.y
        let both = configuration.outerEnabled
        let sizing = configuration.sizing
        let fullFit = min(scale, min(left, right, down, up) / sizing.extent(outerEnabled: both))
        let shortX = min(left, right)
        let shortY = min(up, down)
        let verticalEdge = shortX <= shortY
        let halfRoom = verticalEdge ? min(shortY, max(left, right)) : min(shortX, max(up, down))
        // The narrower angle at an edge or corner needs more circumference
        // for eight labels. Preserve the user's crossover fraction on each fan.
        let half = (inner: sizing.innerRadius + 64, outer: sizing.outerRadius + 56)
        let quarter = (inner: sizing.innerRadius + 148, outer: sizing.outerRadius + 134)
        let halfFit = min(scale, halfRoom / ((both ? half.outer : half.inner) + 46))
        let cornerFit = min(scale, min(max(left, right), max(up, down)) / ((both ? quarter.outer : quarter.inner) + 46))
        let start: Int
        let order: [Int]
        let radii: (inner: CGFloat, outer: CGFloat)

        if fullFit >= 0.80 * scale || fullFit >= max(halfFit, cornerFit) {
            unit = fullFit
            radii = (sizing.innerRadius, sizing.outerRadius)
            start = 0
            step = .pi / 4
            order = Array(0..<8)
        } else if halfFit >= 0.78 * scale || halfFit >= cornerFit {
            unit = halfFit
            radii = half
            start = verticalEdge ? (left < right ? 0 : 4) : (up < down ? 2 : 6)
            step = .pi / 7
            order = [0, 1, 7, 2, 6, 3, 5, 4]
        } else {
            unit = cornerFit
            radii = quarter
            start = right >= left ? (up >= down ? 0 : 2) : (up >= down ? 6 : 4)
            step = .pi / 14
            order = [0, 7, 6, 1, 5, 4, 3, 2]
        }

        startAngle = CGFloat(start) * .pi / 4
        hubRadius = 30 * scale
        innerRadius = max(radii.inner * unit, hubRadius + (sizing.innerButton * 0.57 + 6) * unit)
        outerRadius = both ? radii.outer * unit : nil
        let gap = radii.outer * unit - innerRadius
        switchRadius = innerRadius + gap * sizing.switchFraction
        cancelRadius = (outerRadius ?? innerRadius) + CGFloat(configuration.cancelDistance.rawValue) * unit

        // Shrink labels only where the available arc or screen edge requires it.
        let cap = min((gap - 5 * unit) / 1.14, (min(left, right, up, down) - 2) / 0.57)
        innerDiameter = min(sizing.innerButton * unit, 2 * innerRadius * sin(step / 2) - 5 * unit, cap)
        outerDiameter = min(sizing.outerButton * unit, 2 * radii.outer * unit * sin(step / 2) - 5 * unit, cap)
        var result = [Item]()
        var bounds = CGRect(origin: center, size: .zero)
        for ring in OrbRing.allCases where ring == .inner || both {
            let radius = ring == .inner ? innerRadius : radii.outer * unit
            for (i, offset) in order.enumerated() {
                let slot = ring.slots.lowerBound + (start + offset) % 8
                let angle = startAngle + CGFloat(i) * step
                let point = CGPoint(x: center.x + sin(angle) * radius, y: center.y + cos(angle) * radius)
                result.append(Item(id: slot, shortcut: configuration.shortcuts[slot], point: point, angle: angle))
                bounds = bounds.union(CGRect(origin: point, size: .zero))
            }
        }
        items = result
        let padding = max(innerDiameter, outerDiameter) * 0.60 + 12
        frame = bounds.insetBy(dx: -padding, dy: -padding).intersection(screen).integral
    }

    package func hitTest(_ point: CGPoint) -> OrbShortcut? { selection(at: point)?.shortcut }

    package func selection(at point: CGPoint, previous: Item? = nil, start: CGPoint? = nil) -> Item? {
        let dx = point.x - center.x, dy = point.y - center.y
        let distance = hypot(dx, dy)
        guard distance > hubRadius, distance <= cancelRadius else { return nil }

        let bias = previous.map { $0.ring == .inner ? switchBuffer : -switchBuffer } ?? 0
        let outer = outerRadius != nil && distance >= switchRadius + bias
        let ring: OrbRing = outer ? .outer : .inner

        // Near the hub, respect the initial swipe even if the finger landed
        // off-center. At the labels, follow the exact displayed direction.
        let origin = start ?? center
        let weight = max(0, (innerRadius - distance) / (innerRadius - hubRadius))
        let angle = atan2(dx - (origin.x - center.x) * weight, dy - (origin.y - center.y) * weight)
        var best: Item?
        var leastError = CGFloat.infinity
        for item in items where item.ring == ring {
            let delta = angle - item.angle
            let error = abs(atan2(sin(delta), cos(delta)))
            // A narrow angular detent prevents oscillation on sector boundaries.
            let stickiness = previous.map { $0.id % 8 == item.id % 8 ? step * 0.12 : 0 } ?? 0
            if error - stickiness < leastError {
                best = item
                leastError = error - stickiness
            }
        }
        return best
    }
}
