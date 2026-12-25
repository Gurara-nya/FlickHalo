import Foundation

/// Distances are stored at the compact control scale. The layout and editor
/// both multiply by the user's control scale before displaying point values.
package struct OrbWheelSizing: Equatable, Codable, Sendable {
    package enum Metric: CaseIterable, Identifiable, Sendable {
        case innerRadius, outerRadius, switchDistance, innerButton, outerButton
        package var id: Self { self }
        var title: String {
            switch self {
            case .innerRadius: "内圈半径"
            case .outerRadius: "外圈半径"
            case .switchDistance: "切换距离"
            case .innerButton: "内圈按钮"
            case .outerButton: "外圈按钮"
            }
        }
    }

    private static let minimumGap: CGFloat = 76
    private static let clearance: CGFloat = 15
    package private(set) var innerRadius: CGFloat = 91
    package private(set) var outerRadius: CGFloat = 178
    package private(set) var switchDistance: CGFloat = 140
    package private(set) var innerButton: CGFloat = 58
    package private(set) var outerButton: CGFloat = 58

    package init() {}

    package func limits(_ metric: Metric) -> ClosedRange<CGFloat> {
        let byGap = ((outerRadius - innerRadius - 7) / 1.14).rounded(.down)
        switch metric {
        case .innerRadius: return 74...150
        case .outerRadius: return 150...280
        case .switchDistance: return (innerRadius + Self.clearance)...(outerRadius - Self.clearance)
        case .innerButton:
            let byArc = (2 * innerRadius * sin(.pi / 8) - 6).rounded(.down)
            return 44...min(72, byGap, byArc)
        case .outerButton: return 44...min(72, byGap)
        }
    }

    package subscript(_ metric: Metric) -> CGFloat {
        get {
            switch metric {
            case .innerRadius: innerRadius
            case .outerRadius: outerRadius
            case .switchDistance: switchDistance
            case .innerButton: innerButton
            case .outerButton: outerButton
            }
        }
        set {
            guard newValue.isFinite else { return }
            let range = limits(metric)
            let value = min(max(newValue, range.lowerBound), range.upperBound)
            switch metric {
            case .innerRadius:
                innerRadius = value
                outerRadius = max(outerRadius, innerRadius + Self.minimumGap)
            case .outerRadius:
                outerRadius = value
                innerRadius = min(innerRadius, outerRadius - Self.minimumGap)
            case .switchDistance: switchDistance = value
            case .innerButton: innerButton = value
            case .outerButton: outerButton = value
            }
            if metric == .innerRadius || metric == .outerRadius {
                constrainContents()
            }
        }
    }

    private mutating func constrainContents() {
        let limits = limits(.switchDistance)
        switchDistance = min(max(switchDistance, limits.lowerBound), limits.upperBound)
        innerButton = min(innerButton, self.limits(.innerButton).upperBound)
        outerButton = min(outerButton, self.limits(.outerButton).upperBound)
    }

    var switchFraction: CGFloat { (switchDistance - innerRadius) / (outerRadius - innerRadius) }

    func extent(outerEnabled: Bool) -> CGFloat {
        outerEnabled ? outerRadius + outerButton * 0.57 + 6 : innerRadius + innerButton * 0.57 + 6
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        self[.innerRadius] = try container.decode(CGFloat.self, forKey: .innerRadius)
        self[.outerRadius] = try container.decode(CGFloat.self, forKey: .outerRadius)
        self[.switchDistance] = try container.decode(CGFloat.self, forKey: .switchDistance)
        self[.innerButton] = try container.decode(CGFloat.self, forKey: .innerButton)
        self[.outerButton] = try container.decode(CGFloat.self, forKey: .outerButton)
    }
}

package struct OrbDoubleTap: Codable, Equatable, Sendable {
    package enum Effect: String, CaseIterable, Codable, Identifiable, Sendable {
        case ripple, bounce, none
        package var id: Self { self }
        var title: String {
            switch self {
            case .ripple: "涟漪"
            case .bounce: "回弹"
            case .none: "无"
            }
        }
    }

    package var enabled = true
    package var shortcut = OrbShortcut.command(.touchKeyboard)
    package var interval: TimeInterval = 0.28
    package var effect = Effect.ripple
    package static let intervalRange: ClosedRange<TimeInterval> = 0.18...0.5
    package init() {}
}
