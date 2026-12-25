import AppKit
import FlickHaloKit

@MainActor
func orbPositionChecks(store: CredentialStore) -> [(Bool, String)] {
    guard let screen = NSScreen.screens.first else { return [] }
    let suite = "FlickHaloOrbPositionTests-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    // Older versions could persist a forced edge preference.
    defaults.set(true, forKey: "flickhalo.snapOrbToScreenEdge")
    let settings = AppSettings(defaults: defaults, credentialStore: store)
    let center = CGPoint(x: screen.visibleFrame.midX.rounded(), y: screen.visibleFrame.midY.rounded())
    settings.savedOrbCenter = center
    let app = AppCoordinator(settings: settings)
    let panel = NonActivatingPanel(contentRect: CGRect(origin: .zero, size: app.currentOrbSize))
    app.attachPanel(panel)
    let restored = CGPoint(x: panel.frame.midX, y: panel.frame.midY) == center
    app.expandPod(tab: .keystrip)
    app.collapseToOrb()
    let retained = CGPoint(x: panel.frame.midX, y: panel.frame.midY) == center
    app.movePanelByScreenDelta(dx: -60, dy: 31)
    app.finishPanelDrag()
    let moved = CGPoint(x: center.x - 60, y: center.y + 31)
    let stored = AppSettings(defaults: defaults, credentialStore: store).savedOrbCenter == moved
    settings.orbMoveDelay = 0.7
    settings.orbWheel.assign(.command(.paste), at: 0)
    settings.orbWheel.assign(.command(.snippets), at: 7)
    var hotkey = OrbHotkey()
    hotkey.option = true
    hotkey.name = "存储"
    let selectedApp = OrbApplication(url: URL(fileURLWithPath: "/System/Applications/Calculator.app"))
    let launch = OrbShortcut.application(selectedApp ?? OrbApplication(bundleID: "com.apple.calculator", name: "计算器"))
    settings.orbWheel.assign(launch, at: 9)
    settings.orbWheel.assign(.hotkey(hotkey), at: 13)
    settings.orbWheel.assign(.command(.paste), at: 8)
    settings.orbWheel.cancelDistance = .far
    settings.orbWheel.outerEnabled = false
    let updated = AppSettings(defaults: defaults, credentialStore: store)
    let custom = updated.orbWheel.shortcuts
    defaults.removeObject(forKey: "flickhalo.orbWheel.v2")
    let legacy = ["paste","undo","keyboard","copy","snippets","askAI","draft","redo"]
    defaults.set(try? JSONEncoder().encode(legacy), forKey: "flickhalo.orbShortcuts")
    let migrated = AppSettings(defaults: defaults, credentialStore: store).orbWheel
    let missing = OrbApplication(bundleID: "example.invalid.not-found", path: "/System/Applications/Calculator.app", name: "Missing")
    var soloReturn = OrbHotkey()
    soloReturn.key = "Return"
    soloReturn.command = false
    var soloForwardDelete = OrbHotkey()
    soloForwardDelete.key = "ForwardDelete"
    soloForwardDelete.command = false
    var bareLetter = OrbHotkey()
    bareLetter.key = "A"
    bareLetter.command = false
    let newCommands: [OrbCommand] = [.returnKey, .shiftReturn, .tab, .space, .forwardDelete, .systemKeyboard, .missionControl, .screenshot]
    let agentPlist = LaunchAtLogin.launchAgentDictionary(bundlePath: "/Applications/FlickHalo.app")
    let agentArgs = agentPlist["ProgramArguments"] as? [String] ?? []
    let agentValid = (agentPlist["Label"] as? String) == "io.github.gurara-nya.FlickHalo"
        && agentArgs == ["/usr/bin/open", "-a", "/Applications/FlickHalo.app"]
        && (agentPlist["RunAtLoad"] as? Bool) == true
    return [(updated.orbMoveDelay == 0.7 && custom[0] == .command(.paste) && custom[4] == .command(.copy) && custom[7] == .command(.snippets) && Set(custom.prefix(8)).count == 8,
             "Custom commands swap existing slots and persist with the hold delay"),
            (OrbShortcut.defaults[5] == .command(.returnKey) && newCommands.allSatisfy { OrbCommand.allCases.contains($0) },
             "Default inner ring puts Return in slot 5 and exposes standalone key/system orb commands"),
            (soloReturn.valid && soloForwardDelete.valid && !bareLetter.valid,
             "Custom orb keys allow standalone special keys while rejecting bare letters"),
            (agentValid, "Launch-at-login fallback LaunchAgent plist targets the app bundle cleanly"),
            (custom[8] == .command(.paste) && custom[9] == launch && custom[13] == .hotkey(hotkey) && hotkey.valid,
             "Application and custom key assignments persist without changing the inner ring"),
            (!updated.orbWheel.outerEnabled && updated.orbWheel.cancelDistance == .far && updated.orbWheel.activeSlots.count == 8,
             "Hiding the outer ring keeps its shortcuts and preferred travel"),
            (migrated.shortcuts.prefix(8).elementsEqual(legacy.compactMap(OrbCommand.init(rawValue:)).map(OrbShortcut.command))
             && migrated.outerEnabled && migrated.shortcuts.count == 16, "Migrate the eight legacy commands without losing their order"),
            (selectedApp?.resolvedURL != nil && missing.resolvedURL == nil && OrbApplication(url: URL(fileURLWithPath: "/tmp/file.txt")) == nil,
             "Application resolution checks bundle identity and rejects non-app URLs"),
            (restored, "Launch preserves a free orb position despite old snap preferences"),
            (retained, "Expanding and collapsing keeps the orb at the user's point"),
            (stored, "Free placement persists both coordinates")]
}

func orbGestureChecks() -> [(Bool, String)] {
    let center = CGPoint(x: 450, y: 360)
    let screen = CGRect(x: 0, y: 0, width: 1024, height: 768)
    var single = OrbWheelConfiguration()
    single.outerEnabled = false
    let layout = OrbWheelLayout(center: center, visibleFrame: screen, scale: 1, configuration: single)
    func gesture() -> OrbGesture {
        OrbGesture(start: center, timestamp: 1, moveDelay: 0.5, layout: layout)
    }
    var checks: [(Bool, String)] = []
    var click = gesture()
    for _ in 0..<6 {
        click.update(at: CGPoint(x: 454, y: 365), timestamp: 1.1)
        click.update(at: CGPoint(x: 447, y: 359), timestamp: 1.2)
    }
    checks.append((click.finish(at: center, timestamp: 1.28) == .dictate, "A shaky tap still starts dictation"))
    var hold = gesture()
    hold.update(at: center, timestamp: 1.51)
    checks.append((hold.phase == .moving && hold.finish(at: center, timestamp: 1.8) == .cancel, "Holding still never starts voice or runs a command"))
    var move = OrbGesture(start: CGPoint(x: 463, y: 350), timestamp: 1, moveDelay: 0.5, layout: layout)
    move.update(at: CGPoint(x: 492, y: 372), timestamp: 1.55)
    checks.append((move.finish(at: CGPoint(x: 563, y: 450), timestamp: 2) == .place(CGPoint(x: 550, y: 460)), "Long press keeps the original finger offset when moving"))
    var swipe = gesture()
    swipe.update(at: CGPoint(x: 450, y: 379), timestamp: 1.07)
    swipe.update(at: CGPoint(x: 450, y: 451), timestamp: 1.9)
    checks.append((swipe.phase == .choosing && swipe.selected == .command(.copy), "Swiping before the hold threshold locks the wheel, even after a long pause"))
    checks.append((swipe.finish(at: CGPoint(x: 450, y: 266), timestamp: 2.2) == .shortcut(.command(.paste)), "Lift activates the final target, not the first crossed item"))
    var cancel = gesture()
    cancel.update(at: CGPoint(x: 450, y: 458), timestamp: 1.08)
    checks.append((cancel.finish(at: center, timestamp: 1.7) == .cancel, "Sliding back to the hub cancels and never dictates"))
    var miss = gesture()
    checks.append((miss.finish(at: CGPoint(x: 450, y: 398), timestamp: 1.09) == .shortcut(.command(.copy)), "A deliberate short swipe selects a direction without touching the button"))
    var beyond = gesture()
    beyond.update(at: CGPoint(x: 450, y: 456), timestamp: 1.08)
    checks.append((beyond.finish(at: CGPoint(x: 450, y: 518), timestamp: 1.23) == .shortcut(.command(.copy)), "Single ring keeps its command after passing the button"))
    var sectors = true
    for angle in 0..<360 {
        let r = Double(angle) * .pi / 180
        for distance in [42.0, 62.0, 120.0, 153.0] {
            let point = CGPoint(x: center.x + distance * sin(r), y: center.y + distance * cos(r))
            sectors = sectors && layout.hitTest(point) == OrbShortcut.defaults[((angle + 22) / 45) % 8]
        }
    }
    checks.append((sectors, "Every angle in the active range maps to the nearest sector without gaps"))
    var outside = gesture()
    outside.update(at: CGPoint(x: 450, y: 455), timestamp: 1.06)
    checks.append((outside.finish(at: CGPoint(x: 451, y: 605), timestamp: 1.18) == .cancel, "Releasing well beyond the wheel cancels"))
    var flick = gesture()
    checks.append((flick.finish(at: CGPoint(x: 450, y: 455), timestamp: 1.1) == .shortcut(.command(.copy)), "A fast flick can finish without intermediate events"))

    var delayed = OrbGesture(start: center, timestamp: 0, moveDelay: 0.7, layout: layout)
    delayed.update(at: CGPoint(x: 450, y: 455), timestamp: 0.6)
    checks.append((delayed.selected == .command(.copy) && delayed.phase == .choosing, "A longer configured hold still allows an early swipe"))
    var quick = OrbGesture(start: center, timestamp: 0, moveDelay: 0.35, layout: layout)
    checks.append((quick.finish(at: CGPoint(x: 450, y: 455), timestamp: 0.36) == .place(CGPoint(x: 450, y: 455)), "A shorter configured hold moves instead of choosing"))
    let revised = OrbWheelLayout(center: center, visibleFrame: screen, scale: 1, configuration: OrbWheelConfiguration(inner: [OrbCommand.snippets, .cut, .redo, .keyboard, .askAI, .draft, .undo, .selectAll].map(OrbShortcut.command)))
    checks.append((revised.hitTest(CGPoint(x: 450, y: 456)) == .command(.snippets) && revised.hitTest(CGPoint(x: 450, y: 264)) == .command(.askAI), "Hit testing uses custom commands in their configured positions"))

    let dual = OrbWheelLayout(center: center, visibleFrame: screen, scale: 1, configuration: OrbWheelConfiguration())
    func up(_ distance: CGFloat) -> CGPoint { CGPoint(x: center.x, y: center.y + distance) }
    var continuous = true
    for angle in 0..<360 {
        let radians = CGFloat(angle) * .pi / 180
        let slot = ((angle + 22) / 45) % 8
        for d: CGFloat in [31, 52, 102, 135, 150, 208, 268] {
            let point = CGPoint(x: center.x + d * sin(radians), y: center.y + d * cos(radians))
            continuous = continuous && dual.selection(at: point)?.id == (d <= 135 ? slot : slot + 8)
        }
    }
    checks.append((continuous, "Both directional bands cover every angle, including past the icons"))
    checks.append((dual.hitTest(up(dual.hubRadius)) == nil && dual.hitTest(up(dual.hubRadius + 1)) != nil
                   && dual.hitTest(up(dual.cancelRadius)) != nil && dual.hitTest(up(dual.cancelRadius + 1)) == nil,
                   "Only the hub and beyond the travel limit cancel"))
    var deep = OrbGesture(start: center, timestamp: 0, moveDelay: 0.5, layout: dual)
    deep.update(at: up(112), timestamp: 0.1)
    deep.update(at: up(dual.switchRadius + 2), timestamp: 0.14)
    let stableInside = deep.selectedItem?.id == 0
    deep.update(at: up(dual.switchRadius + 9), timestamp: 0.18)
    deep.update(at: up(dual.switchRadius - 2), timestamp: 0.22)
    let stableOutside = deep.selectedItem?.id == 8
    deep.update(at: up(dual.switchRadius - 10), timestamp: 0.25)
    checks.append((stableInside && stableOutside && deep.selectedItem?.id == 0, "Ring hysteresis prevents touch jitter in both directions"))
    deep.update(at: up(dual.cancelRadius + 25), timestamp: 0.51)
    checks.append((deep.selected == nil && deep.finish(at: up(245), timestamp: 0.6) == .shortcut(.command(.scrollUp)), "Swiping back into range restores a command"))
    let initial = dual.selection(at: up(90))
    let wobble = CGPoint(x: center.x + 37, y: center.y + 82)
    checks.append((dual.selection(at: wobble)?.id == 1 && dual.selection(at: wobble, previous: initial)?.id == 0,
                   "Small angular jitter keeps the previous direction"))
    var offset = OrbGesture(start: CGPoint(x: 474, y: 360), timestamp: 0, moveDelay: 0.5, layout: dual)
    checks.append((offset.finish(at: CGPoint(x: 474, y: 405), timestamp: 0.1) == .shortcut(.command(.copy)),
                   "Short off-center swipes follow the finger's direction"))
    var far = OrbWheelConfiguration()
    far.cancelDistance = .far
    let extended = OrbWheelLayout(center: center, visibleFrame: screen, scale: 1, configuration: far)
    checks.append((extended.hitTest(up(305)) != nil && dual.hitTest(up(305)) == nil, "Custom cancellation distance changes usable travel"))
    var reachable = true
    var separated = true
    var noGaps = true
    for mode in TouchScaleMode.allCases {
        let scale = mode.factor
        for screen in [screen, CGRect(x: -1280, y: -150, width: 1280, height: 720), CGRect(x: 1800, y: 100, width: 600, height: 420)] {
            let d = round(64 * scale) / 2 + 6
            let safe = screen.insetBy(dx: d, dy: d)
            for x in [safe.minX, safe.minX + 111, safe.midX, safe.maxX - 111, safe.maxX] {
                for y in [safe.minY, safe.minY + 110, safe.midY, safe.maxY - 110, safe.maxY] {
                    let c = CGPoint(x: x, y: y)
                    for config in [single, OrbWheelConfiguration()] {
                        let wheel = OrbWheelLayout(center: c, visibleFrame: screen, scale: scale, configuration: config)
                        reachable = reachable && Set(wheel.items.map(\.id)) == Set(config.activeSlots)
                        for (index, item) in wheel.items.enumerated() {
                            let margin = wheel.diameter(for: item.ring) / 2
                            reachable = reachable && screen.insetBy(dx: margin, dy: margin).contains(item.point)
                                && wheel.selection(at: item.point)?.id == item.id
                            for other in wheel.items.dropFirst(index + 1) {
                                separated = separated && hypot(item.point.x - other.point.x, item.point.y - other.point.y) > margin + wheel.diameter(for: other.ring) / 2 + 2
                            }
                        }
                        for degree in stride(from: 0, to: 360, by: 5) {
                            let a = CGFloat(degree) * .pi / 180
                            for r in [wheel.hubRadius + 2, wheel.switchRadius, wheel.cancelRadius - 1] {
                                noGaps = noGaps && wheel.selection(at: CGPoint(x: c.x + r * sin(a), y: c.y + r * cos(a))) != nil
                            }
                        }
                    }
                }
            }
        }
    }
    checks.append((reachable, "Every configured sector stays visible and reachable across displays, edges and corners"))
    checks.append((separated, "Inner and outer labels stay separate at every touch scale"))
    checks.append((noGaps, "Edge fans have no angular or radial dead zones between the thresholds"))
    return checks
}
