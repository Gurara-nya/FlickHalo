import AppKit
import FlickHaloKit

@MainActor
func orbTuningChecks(store: CredentialStore) -> [(Bool, String)] {
    var checks = [(Bool, String)]()
    let suite = "OrbTuningChecks-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, credentialStore: store)
    var wheel = settings.orbWheel
    wheel.assign(.command(.snippets), at: 2)
    wheel.assign(.command(.paste), at: 11)
    wheel.cancelDistance = .far
    // Exercise the exact pre-tuning schema, without any of the new settings.
    struct OldWheel: Encodable {
        let shortcuts: [OrbShortcut]
        let cancelDistance = 156
        let outerEnabled = true
    }
    defaults.set(try? JSONEncoder().encode(OldWheel(shortcuts: wheel.shortcuts)), forKey: "flickhalo.orbWheel.v2")
    let migrated = AppSettings(defaults: defaults, credentialStore: store).orbWheel
    checks.append((migrated.shortcuts == wheel.shortcuts && migrated.cancelDistance == .far &&
                   migrated.sizing == OrbWheelSizing() && migrated.doubleTap.shortcut == .command(.touchKeyboard),
                   "Upgrade a customized two-ring wheel without losing either ring"))
    wheel.sizing[.innerRadius] = 105
    wheel.sizing[.outerRadius] = 235
    wheel.sizing[.switchDistance] = 178
    wheel.sizing[.innerButton] = 52
    wheel.sizing[.outerButton] = 66
    wheel.doubleTap.shortcut = .application(OrbApplication(bundleID: "com.apple.finder", name: "访达"))
    wheel.doubleTap.interval = 0.36
    wheel.doubleTap.effect = .bounce
    settings.orbWheel = wheel
    let loaded = AppSettings(defaults: defaults, credentialStore: store).orbWheel
    checks.append((wheel == loaded && loaded.doubleTap.shortcut.title == "访达", "Tuning and double-tap action, delay and effect survive relaunch"))
    let center = CGPoint(x: 800, y: 520)
    let screen = CGRect(x: 0, y: 0, width: 1600, height: 1040)
    let layout = OrbWheelLayout(center: center, visibleFrame: screen, scale: 1, configuration: loaded)
    checks.append((layout.innerRadius == 105 && layout.outerRadius == 235 && layout.switchRadius == 178 &&
                   layout.diameter(for: .inner) == 52 && layout.diameter(for: .outer) == 66,
                   "Display and hit testing use independently configured ring and button sizes"))
    func up(_ points: CGFloat) -> CGPoint { CGPoint(x: center.x, y: center.y + points) }
    let inside = layout.selection(at: up(155))
    let near = layout.selection(at: up(180), previous: inside)
    let outside = layout.selection(at: up(185), previous: near)
    let back = layout.selection(at: up(170), previous: outside)
    checks.append((inside?.ring == .inner && near?.ring == .inner && outside?.ring == .outer && back?.ring == .inner,
                   "Configured crossover keeps its two-way jitter buffer"))
    var earlier = loaded
    earlier.sizing[.switchDistance] = 128
    let second = OrbWheelLayout(center: center, visibleFrame: screen, scale: 1, configuration: earlier)
    checks.append((second.innerRadius == layout.innerRadius && second.outerRadius == layout.outerRadius &&
                   second.selection(at: up(155))?.ring == .outer, "Moving just the boundary changes which ring fires"))
    earlier.outerEnabled = false
    let single = OrbWheelLayout(center: center, visibleFrame: screen, scale: 1, configuration: earlier)
    checks.append((single.innerRadius == 105 && single.outerRadius == nil &&
                   single.selection(at: up(230))?.ring == .inner && single.cancelRadius == 261,
                   "Single-ring mode retains inner sizing and ignores crossover"))
    earlier.sizing = OrbWheelSizing()
    checks.append((earlier.shortcuts == wheel.shortcuts && earlier.doubleTap == wheel.doubleTap,
                   "Restoring dimensions does not reset shortcuts or double tap"))
    return checks
}

func orbTapChecks() -> [(Bool, String)] {
    var checks = [(Bool,String)]()
    var taps = OrbTapSequence()
    let setting = OrbDoubleTap()
    _ = taps.begin(at: 0)
    let first = taps.end(isTap: true, at: 0.06, configuration: setting)
    checks.append((first == .wait(0.28) && taps.expire() && !taps.expire(), "A single tap starts dictation once, only after the double-tap window"))
    _ = taps.begin(at: 1)
    _ = taps.end(isTap: true, at: 1.04, configuration: setting)
    let pair = taps.begin(at: 1.18)
    let second = taps.end(isTap: true, at: 1.37, configuration: setting)
    checks.append((pair == .second && second == .doubleTap(setting) && !taps.expire(), "A second touch inside the interval suppresses single tap even if it ends later"))
    _ = taps.begin(at: 2)
    _ = taps.end(isTap: true, at: 2.04, configuration: setting)
    _ = taps.begin(at: 2.15)
    let swipe = taps.end(isTap: false, at: 2.45, configuration: setting)
    checks.append((swipe == .ignore && !taps.expire(), "A second touch that slides or holds runs neither tap action"))
    _ = taps.begin(at: 3)
    _ = taps.end(isTap: true, at: 3.1, configuration: setting)
    checks.append((taps.begin(at: 3.42) == .overdue && !taps.expire(), "Delayed timer delivery cannot accept a late second tap"))
    var custom = setting
    custom.interval = 0.46
    custom.shortcut = .command(.snippets)
    _ = taps.begin(at: 4)
    _ = taps.end(isTap: true, at: 4.1, configuration: custom)
    _ = taps.begin(at: 4.50)
    checks.append((taps.end(isTap: true, at: 4.54, configuration: custom) == .doubleTap(custom), "A slower configured pair uses its custom action"))
    _ = taps.begin(at: 5)
    _ = taps.end(isTap: true, at: 5.08, configuration: setting)
    taps.cancel()
    checks.append((!taps.expire() && taps.begin(at: 5.12) == .first, "Cancelling a pending tap also clears its second-tap state"))
    custom.enabled = false
    checks.append((taps.end(isTap: true, at: 6.1, configuration: custom) == .dictate && !taps.expire(), "Disabling double tap preserves immediate single tap"))
    return checks
}

func orbGeometryChecks() -> [(Bool,String)] {
    var constrained = true
    var selectable = true
    var withoutOverlap = true
    var switches = true
    var inBounds = true
    let displays = [CGRect(x: -1200, y: 40, width: 1200, height: 800),
                    CGRect(x: 1800, y: -270, width: 600, height: 420)]
    for i: CGFloat in [74, 91, 150] {
        for o: CGFloat in [150, 178, 280] {
            for button: CGFloat in [44, 72] {
                for edge: CGFloat in [0, 500] {
                    var config = OrbWheelConfiguration()
                    config.sizing[.outerRadius] = o
                    config.sizing[.innerRadius] = i
                    config.sizing[.innerButton] = button
                    config.sizing[.outerButton] = 116 - button
                    config.sizing[.switchDistance] = edge
                    let s = config.sizing
                    constrained = constrained && (s.outerRadius - s.innerRadius >= 76) &&
                        (s.innerRadius + 15...s.outerRadius - 15).contains(s.switchDistance)
                    for mode in TouchScaleMode.allCases {
                        let scale = mode.factor
                        for screen in displays {
                            let area = screen.insetBy(dx: 32*scale+6, dy: 32*scale+6)
                            for x in [area.minX, area.minX+132, area.midX, area.maxX] {
                                for y in [area.minY, area.midY, area.maxY] {
                                    let center = CGPoint(x:x, y:y)
                                    let layout = OrbWheelLayout(center: center, visibleFrame: screen,
                                                                scale: scale, configuration: config)
                                    guard let outer = layout.outerRadius else { return [(false,"Missing outer ring")] }
                                    switches = switches && (layout.innerRadius < layout.switchRadius &&
                                        layout.switchRadius < outer && outer < layout.cancelRadius)
                                    let innerD = layout.diameter(for: .inner)
                                    let outerD = layout.diameter(for: .outer)
                                    withoutOverlap = withoutOverlap && (innerD > 0 && outerD > 0 &&
                                        layout.innerRadius - 0.57 * innerD > layout.hubRadius &&
                                        layout.innerRadius + 0.57 * (innerD + outerD) < outer)
                                    for item in layout.items {
                                        let d = 0.57 * layout.diameter(for: item.ring)
                                        inBounds = inBounds && screen.insetBy(dx: d, dy: d).contains(item.point)
                                        selectable = selectable && layout.selection(at: item.point)?.id == item.id
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    var size = OrbWheelSizing()
    size[.innerRadius] = 150
    size[.outerRadius] = 120
    size[.innerButton] = 10_000
    size[.outerButton] = -12
    let before = size
    size[.innerRadius] = CGFloat.infinity
    return [(constrained && size == before && size.innerRadius == 74 && size.outerRadius == 150 && size.outerButton == 44,
             "Extreme slider changes clamp sizes and preserve crossover clearance"),
            (selectable, "Every button center remains selectable with custom sizes"),
            (withoutOverlap, "Thin and thick bands leave space around hub and between rings"),
            (switches, "Custom switch and cancellation thresholds remain ordered on every display"),
            (inBounds, "Extreme ring shapes stay within the visible screen at corners and edges")]
}
