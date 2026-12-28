import AppKit
@testable import FlickHaloKit

@main @MainActor
struct VerifyKeyboardUI {
    static func main() {
        _ = NSApplication.shared
        measureComposition()
        if !CommandLine.arguments.contains("--offscreen") { checkPanel() }
    }

    static func measureComposition() {
        let size = CGSize(width: 1056, height: 360)
        let surface = KeySurface(frame: CGRect(origin: .zero, size: size))
        surface.appearance = NSAppearance(named: .aqua)
        let context = CGContext(data: nil, width: 2112, height: 720, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: 720)
        context.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        var sample = Composition()
        sample.raw = "nihao"
        sample.preedit = "ni hao"
        sample.words = ["你好", "你号", "拟好", "你", "泥", "拟", "呢", "尼", "逆"]
        var timings = [Double](), reused = 0
        for i in 0..<110 {
            let oldImage = surface.restingCache?.image
            let start = CACurrentMediaTime()
            autoreleasepool {
                surface.update(i.isMultiple(of: 2) ? Composition() : sample, revision: UInt64(i))
                context.clear(surface.bounds)
                surface.effectiveAppearance.performAsCurrentDrawingAppearance { surface.draw(surface.bounds) }
            }
            let elapsed = CACurrentMediaTime() - start
            if i >= 10 {
                if oldImage != nil && oldImage === surface.restingCache?.image { reused += 1 }
                timings.append(elapsed * 1000)
            }
        }
        timings.sort()
        print(String(format: "Offscreen draws: median %.2f ms, p95 %.2f ms, cache reuse %d/100",
                     timings[49], timings[94], reused))
        precondition(reused == 100, "Composition changes rebuilt the resting keyboard")
    }

    static func checkPanel() {
        let panel = KeyboardPanel()
        let surface = panel.surface
        let screen = NSScreen.main!.visibleFrame
        let frame = CGRect(x: screen.midX - 400, y: screen.midY - 135, width: 800, height: 270)
        surface.split = true
        var keys = [KeyFace]()
        surface.action = { keys.append($0) }
        panel.show(frame)
        defer { panel.hide(immediate: true) }
        func hitsKeyboard(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let point = CGPoint(x: frame.minX + x, y: frame.minY + y)
            let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
            return panel.window.windowNumber == number ||
                panel.window.childWindows?.contains(where: { $0.windowNumber == number }) == true
        }
        func waitFor(_ description: String, _ ready: () -> Bool) {
            let deadline = CACurrentMediaTime() + 2
            while !ready() && CACurrentMediaTime() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.025))
            }
            precondition(ready(), description)
        }
        waitFor("Both banks and toolbar must accept clicks with an open center") {
            hitsKeyboard(50, 120) && !hitsKeyboard(400, 120) && hitsKeyboard(740, 120) && hitsKeyboard(400, 242)
        }
        let regions = panel.window.childWindows ?? []
        let targets: [KeyFace] = [.space, .glyph("t"), .glyph("y"), .glyph("a"), .glyph("l"), .enter]
        var count = 0
        for cell in surface.cachedKeys() where targets.contains(cell.face) {
            let global = panel.window.convertPoint(toScreen: surface.convert(cell.rect.center, to: nil))
            guard let region = regions.first(where: { $0.frame.contains(global) }) else { fatalError("Missing region") }
            // Call the local view directly. Never post to the session or another app.
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: region.convertPoint(fromScreen: global),
                    modifierFlags: [], timestamp: 1, windowNumber: region.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1)!
                if type == .leftMouseDown { region.contentView!.mouseDown(with: event) }
                else { region.contentView!.mouseUp(with: event) }
            }
            precondition(keys == [cell.face], "Unexpected output from \(cell.face)")
            count += 1
            keys.removeAll()
        }
        precondition(count == 7, "Expected letters, Return and both spaces")
        surface.symbolDrawer = true
        waitFor("Drawer must reclaim the opening") { hitsKeyboard(400, 120) }
        surface.symbolDrawer = false
        waitFor("Closing the drawer restores click-through") { !hitsKeyboard(400, 120) && hitsKeyboard(50, 120) }
        _ = panel.drag(frame.center, phase: .leftMouseDown, screen: screen)
        surface.cancel()
        precondition(!panel.dragging, "Interrupted drag must release the panel")
        panel.hide(immediate: false)
        panel.hide(immediate: false)
        waitFor("No invisible windows after repeated dismissal") {
            !panel.window.isVisible && regions.allSatisfy { !$0.isVisible } && !hitsKeyboard(50, 120)
        }
        print("PASS: split input, click-through, drawer, drag cancellation and dismissal")
    }
}
