import AppKit
import FlickHaloKit

@MainActor
func keyboardChecks() async -> [(Bool, String)] {
    var checks: [(Bool, String)] = []
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = RimePinyin.shared
    do {
        try await engine.prepare(directory: root)
        var elapsed: [Double] = []
        for (raw, expected) in [("nihao","你好"), ("zhongguo","中国"), ("beijing","北京"), ("womenjintianqugongyuan","我们今天去公园")] {
            var c = try await engine.process(.cancel)
            for key in raw {
                let start = CACurrentMediaTime()
                c = try await engine.process(.letter(String(key)))
                elapsed.append(CACurrentMediaTime() - start)
            }
            checks.append((c.raw == raw && c.words.contains(expected), "Offline composition " + raw))
            if let index = c.words.firstIndex(of: expected) {
                c = try await engine.process(.pick(index))
                checks.append((c.commit == expected && c.raw.isEmpty, "Commit once " + raw))
            }
        }
        print("Rime warm p95 (\(elapsed.count)): \(elapsed.sorted()[Int(Double(elapsed.count)*0.95)]*1000) ms")
        _ = try await engine.process(.cancel)
        for ch in "nihap" { _ = try await engine.process(.letter(String(ch))) }
        let corrected = try await engine.process(.backspace)
        let choices = try await engine.process(.letter("o"))
        checks.append((corrected.raw == "niha" && choices.words.first == "你好", "Correct pinyin with backspace"))
        if choices.words.count > 10 {
            let alternate = try await engine.process(.pick(10))
            checks.append((alternate.commit == choices.words[10] || alternate.preedit.hasPrefix(choices.words[10]), "Later page or segment selection"))
        } else { checks.append((false, "Later page available")) }
        try await engine.resetLearning()
        let reset = try await engine.process(.letter("a"))
        checks.append((reset.raw == "a" && !reset.words.isEmpty, "Local learning reset reopens isolated dictionary"))
        _ = try await engine.process(.cancel)
        checks += await interactionChecks()
        await engine.shutdown()
    } catch { checks.append((false, "Rime startup and processing \(error)")) }
    return checks
}

@MainActor
private func interactionChecks() async -> [(Bool, String)] {
    var result = [(Bool, String)]()
    func expect(_ ok: Bool,_ description: String) { result.append((ok, description)) }
    var gate = KeyboardGate()
    expect(gate.begin(.notification) == nil, "Restored focus alone does not request a keyboard")
    let a = gate.begin(.click)!, b = gate.begin(.click)!
    expect(!gate.confirm(a,.click) && gate.confirm(b,.click), "Ignore out of order AX replies")
    let obsolete = gate.begin(.notification)!
    gate.dismiss(manual: true)
    expect(!gate.confirm(obsolete,.notification) && gate.begin(.notification) == nil &&
           gate.suppressed, "Manual dismissal survives stale replies and focus notifications")
    let reopen = gate.begin(.click)!
    expect(gate.confirm(reopen,.click) && gate.visible && !gate.suppressed, "Fresh click reopens even on the same field")
    gate.dismiss()
    gate.hardware = true
    expect(gate.begin(.click) == nil && gate.begin(.manual) != nil, "Physical keyboard suppresses only automatic display")
    gate.hardware = false
    gate.automatic = false
    expect(gate.begin(.click) == nil && gate.begin(.manual) != nil, "Manual only mode")
    func device(_ name: String, _ usage: Int, _ transport: String = "USB", vendor: Int = 2, product: Int = 3) -> Bool {
        KeyboardHardware.physical(page: 1, usage: usage, builtIn: false, transport: transport, vendor: vendor,
                                  product: product, name: name, tablet: true)
    }
    expect(device("Keyboard",6) && device("Wireless",6,"Bluetooth") && !device("Virtual",6) &&
           !device("Pen",2) && !device("Trackpad",6) && !device("M720",6,vendor:1133,product:45077) &&
           !device("Cover",6,"Serial",vendor:0x22d9,product:0x3869), "HID classification excludes pointing and virtual collections")
    var mods = KeyboardModifiers()
    mods.toggle(at: 0); mods.consume()
    expect(!mods.shift,"Single shift resets after one key")
    mods.toggle(at: 1); mods.toggle(at: 1.26); mods.command = true; mods.consume()
    expect(mods.shift && mods.caps && !mods.command, "Clocked double Shift locks and Command is one-shot")
    mods.toggle(at: 1.65)
    expect(!mods.caps && !mods.shift,"Unlock caps")
    var touch = KeyTracking()
    touch.begin(.glyph("w"), x: 0); touch.move(.glyph("e"))
    expect(touch.end() == .glyph("e") && touch.end() == nil, "Slide correction commits exactly once")
    touch.begin(.glyph("w"), x: 0); touch.move(nil)
    expect(touch.end() == nil,"Release outside cancels")
    touch.begin(.erase, x: 0); touch.move(nil); touch.move(.erase)
    expect(touch.started == nil && touch.end() == nil,"Leaving delete terminates repeat until new press")
    touch.begin(.space,x: 20)
    expect(touch.scrub(49) == 2 && touch.scrub(32) == -1 && touch.end() == nil,"Space cursor scrub never inserts a trailing space")
    var layoutOK = true, pitchOK = true
    for rect in [CGRect(x:0,y:0,width:2560,height:1328),CGRect(x:-1200,y:80,width:1024,height:1366),
                 CGRect(x:85,y:45,width:1024,height:700),CGRect(x:0,y:0,width:560,height:460)] {
        for floating in [true,false] {
            for scale in [1.0,1.12,1.25] {
                let frame = KeyboardLayout.panel(in:rect,floating:floating,scale:scale,position:CGPoint(x:1.2,y:-1))
                layoutOK = layoutOK && rect.contains(frame)
                let bounds = CGRect(origin:.zero,size:frame.size)
                for page in 0...2 {
                    for chinese in [false,true] {
                        let cells = KeyboardLayout.keys(size:frame.size,page:page,chinese:chinese,shifted:false)
                        layoutOK = layoutOK && cells.count == 39 && cells.allSatisfy { bounds.contains($0.rect) }
                        pitchOK = pitchOK && cells.allSatisfy { $0.rect.width >= 44 && $0.rect.height >= 44 }
                    }
                }
            }
        }
    }
    expect(layoutOK,"Keyboard geometry across orientation, side Dock, pages and negative display origins")
    expect(pitchOK,"Hit cells stay at least 44pt on tested displays")
    let frame = KeyboardLayout.panel(in: CGRect(x:0,y:0,width:1400,height:850), floating:false,scale:1,position:nil,
                                     avoiding:CGRect(x:502,y:112,width:2,height:20))
    expect(frame.minY > 132,"Move clear of the insertion caret")
    let session = KeyboardSession()
    var output = [Stroke]()
    session.valid = { _ in true }
    session.deliver = { stroke,_ in output.append(stroke); return true }
    func type(_ raw:String) { for c in raw {session.enqueue(.glyph(String(c)),language:.chinese)} }
    type("nihao")
    session.enqueue(.enter,language:.chinese)
    session.enqueue(.enter,language:.chinese)
    await session.flush()
    expect(output == [.text("nihao"),.key("return")],"Return commits raw input without sending a message")
    output = []
    type("nihao"); session.enqueue(.space,language:.chinese)
    session.enqueue(.glyph("，"), language:.chinese)
    for ch in "Mac!" { session.enqueue(.glyph(String(ch)),language:.english) }
    await session.flush()
    expect(output == [.text("你好"),.text("，"),.text("M"),.text("a"),.text("c"),.text("!")],"Rapid mixed input preserves order and punctuation")
    output = []
    type("ni"); await session.flush()
    let old = session.revision
    type("hao"); session.enqueue(.pick(0,old),language:.chinese); await session.flush()
    expect(output.isEmpty && session.composition.raw == "nihao","Stale candidate touch is ignored")
    let live = session.revision
    session.enqueue(.pick(0,live),language:.chinese)
    session.enqueue(.pick(0,live),language:.chinese)
    await session.flush()
    expect(output == [.text("你好")],"Duplicate candidate release cannot replay a commit")
    output = []
    type("zhongguo"); await session.flush()
    session.enqueue(.space,language:.chinese)
    session.invalidate()
    type("beijing");await session.flush()
    expect(output.isEmpty && session.composition.raw == "beijing","Changing fields drops queued commits and partially composed text")
    session.invalidate()
    session.enqueue(.glyph("b"),language:.system)
    await session.flush()
    expect(output == [.key("b")],"System input source bypasses the built-in dictionary")
    let count = NSPasteboard.general.changeCount
    output = []
    session.valid = { _ in false }
    session.enqueue(.glyph("a"),language:.english)
    await session.flush()
    expect(output.isEmpty && count == NSPasteboard.general.changeCount,"Permission or target loss causes no delivery or pasteboard write")
    expect(
        AXEditableClassifier.isEditable(
            enabled: true, secure: false, role: "AXWebArea", subrole: nil, explicitEditable: true,
            writableValue: false, writableSelectedText: false, writableSelectedRange: false, hasCharacterCount: false
        ),
        "Editable AXWebArea contenteditable fields are accepted"
    )
    expect(
        AXEditableClassifier.isEditable(
            enabled: true, secure: false, role: "AXTextArea", subrole: nil, explicitEditable: nil,
            writableValue: false, writableSelectedText: false, writableSelectedRange: true, hasCharacterCount: true
        ),
        "Chromium/Electron AXTextArea with selectable range is accepted"
    )
    expect(
        !AXEditableClassifier.isEditable(
            enabled: true, secure: true, role: "AXTextField", subrole: "AXSecureTextField", explicitEditable: true,
            writableValue: true, writableSelectedText: true, writableSelectedRange: true, hasCharacterCount: true
        ) && !AXEditableClassifier.isEditable(
            enabled: true, secure: false, role: "AXButton", subrole: nil, explicitEditable: true,
            writableValue: false, writableSelectedText: false, writableSelectedRange: false, hasCharacterCount: false
        ) && !AXEditableClassifier.isEditable(
            enabled: true, secure: false, role: "AXSlider", subrole: nil, explicitEditable: true,
            writableValue: true, writableSelectedText: false, writableSelectedRange: false, hasCharacterCount: false
        ) && !AXEditableClassifier.isEditable(
            enabled: true, secure: false, role: "AXTextField", subrole: nil, explicitEditable: nil, readOnly: true,
            writableValue: true, writableSelectedText: true, writableSelectedRange: true, hasCharacterCount: true
        ) && !AXEditableClassifier.isEditable(
            enabled: true, secure: false, role: "AXTextField", subrole: nil, explicitEditable: nil,
            writableValue: false, writableSelectedText: false, writableSelectedRange: false, hasCharacterCount: true
        ),
        "Secure fields, interactive controls, and read-only text fields are never classified as editable"
    )
    expect(
        AXEditableClassifier.isEditable(
            enabled: true, secure: false, role: "AXGroup", subrole: nil, explicitEditable: nil,
            writableValue: false, writableSelectedText: true, writableSelectedRange: false, hasCharacterCount: false
        ) && AXEditableClassifier.isEditable(
            enabled: true, secure: false, role: "AXGroup", subrole: nil, explicitEditable: nil,
            writableValue: false, writableSelectedText: false, writableSelectedRange: false, hasCharacterCount: false,
            writableSelectedTextMarkerRange: true
        ) && AXEditableClassifier.isEditable(
            enabled: true, secure: false, role: "AXSearchField", subrole: nil, explicitEditable: nil,
            writableValue: false, writableSelectedText: false, writableSelectedRange: false, hasCharacterCount: false
        ) && AXEditableClassifier.isEditable(
            enabled: true, secure: false, role: "AXTextArea", subrole: nil, explicitEditable: nil,
            writableValue: false, writableSelectedText: false, writableSelectedRange: false, hasCharacterCount: true
        ),
        "Contenteditable containers, search fields, and Electron/Chromium text areas are accepted"
    )

    // Downward dragging and bottom positioning checks
    let testScreen = CGRect(x: 0, y: 0, width: 1400, height: 850)
    let midFloating = CGRect(x: 387, y: 380, width: 626, height: 278)
    let draggedDown = KeyboardLayout.resolveDrag(originFrame: midFloating, delta: CGPoint(x: 0, y: -370), maxUpwardDy: 0, screen: testScreen)
    let draggedDownOvershoot = KeyboardLayout.resolveDrag(originFrame: midFloating, delta: CGPoint(x: 0, y: -520), maxUpwardDy: 0, screen: testScreen)
    if case .save(let movedFrame) = draggedDown, case .save(let clampedFrame) = draggedDownOvershoot {
        expect(movedFrame.minY == 10 && clampedFrame.minY == 10, "Dragging downward from above moves keyboard to bottom instead of dismissing")
    } else {
        expect(false, "Dragging downward from above moves keyboard to bottom instead of dismissing")
    }
    let atBottom = CGRect(x: 387, y: 10, width: 626, height: 278)
    expect(
        KeyboardLayout.resolveDrag(originFrame: atBottom, delta: CGPoint(x: 4, y: -105), maxUpwardDy: 0, screen: testScreen) == .hide,
        "Pulling straight down from the bottom edge dismisses keyboard"
    )
    expect(
        KeyboardLayout.resolveDrag(originFrame: atBottom, delta: CGPoint(x: 0, y: -105), maxUpwardDy: 40, screen: testScreen) != .hide,
        "Dragging up then back down does not accidentally dismiss keyboard"
    )
    let dockedOrigin = CGRect(x: 105, y: 260, width: 1190, height: 350)
    let dockedAtBottom = CGRect(x: 105, y: 10, width: 1190, height: 350)
    let converted = KeyboardLayout.floatingDestination(
        from: dockedAtBottom, rawDeltaX: 0, originFrame: dockedOrigin,
        floatingSize: CGSize(width: 626, height: 278), in: testScreen
    )
    expect(converted.minY == 10, "Dragging a docked keyboard to the bottom places floating keyboard at the bottom")
    let userBottomFloating = KeyboardLayout.panel(
        in: testScreen, floating: true, scale: 1, position: CGPoint(x: 0.5, y: 0.0),
        avoiding: CGRect(x: 500, y: 120, width: 20, height: 20)
    )
    expect(userBottomFloating.minY == 10, "Manual floating keyboard position is preserved instead of jumping away")
    let dockedWithGiantEditor = KeyboardLayout.panel(
        in: testScreen, floating: false, scale: 1, position: nil,
        avoiding: CGRect(x: 100, y: 40, width: 1200, height: 600)
    )
    expect(dockedWithGiantEditor.minY == 10, "Docked keyboard stays at bottom instead of avoiding a full-window multiline editor")

    var focusGate = KeyboardGate()
    focusGate.hardware = true
    expect(focusGate.begin(.focusChange) == nil, "Physical keyboard suppresses focus-change auto-open")
    focusGate.hardware = false
    focusGate.automatic = false
    expect(focusGate.begin(.focusChange) == nil, "Manual-only mode suppresses focus-change auto-open")
    focusGate.automatic = true
    expect(focusGate.begin(.focusChange) != nil, "Automatic mode allows focus-change auto-open")

    // Secure direct input, ASCII virtual keycode map, key flicks, 2D scrub, and symbol drawer checks
    expect(
        AXEditableClassifier.isEditable(
            enabled: true, secure: true, role: "AXTextField", subrole: "AXSecureTextField", explicitEditable: true,
            writableValue: true, writableSelectedText: true, writableSelectedRange: true, hasCharacterCount: true,
            allowSecure: true
        ) && !AXEditableClassifier.isEditable(
            enabled: true, secure: true, role: "AXButton", subrole: nil, explicitEditable: true,
            writableValue: false, writableSelectedText: false, writableSelectedRange: false, hasCharacterCount: false,
            allowSecure: true
        ),
        "Secure direct mode accepts AXSecureTextField while still rejecting interactive controls"
    )
    let asciiSamples = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!@#$%^&*()-_=+[]{}|\\;:'\",.<>/?`~ "
    expect(
        asciiSamples.allSatisfy { MacActionExecutor.mapASCIICharToKey($0) != nil } &&
        MacActionExecutor.mapASCIICharToKey("你") == nil,
        "All printable US-ASCII password/coding characters map to virtual keycodes"
    )
    expect(
        KeyboardLayout.flickGlyph(for: .glyph("q"), chinese: true) == "1" &&
        KeyboardLayout.flickGlyph(for: .glyph("p"), chinese: false) == "0" &&
        KeyboardLayout.flickGlyph(for: .glyph("a"), chinese: false) == "@" &&
        KeyboardLayout.flickGlyph(for: .glyph("d"), chinese: true) == "¥" &&
        KeyboardLayout.flickGlyph(for: .glyph("d"), chinese: false) == "$" &&
        KeyboardLayout.flickGlyph(for: .glyph("。"), chinese: true) == "？" &&
        KeyboardLayout.flickGlyph(for: .glyph("."), chinese: false) == "?",
        "Key flicks map top row to digits and lower rows to Chinese/English punctuation"
    )
    expect(
        SymbolCategory.allCases.allSatisfy { !KeyboardLayout.symbolItems(for: $0).isEmpty } &&
        KeyboardLayout.symbolItems(for: .common).contains(where: { $0.face == .symbolPair("“", "”") }) &&
        KeyboardLayout.symbolItems(for: .coding).contains(where: { $0.label == "=>" }) &&
        KeyboardLayout.symbolItems(for: .controls).contains(where: { $0.face == .escape }),
        "Categorized symbol drawer covers common pairs, coding operators, math, marks, emoji, and control keys"
    )
    expect(
        AXEditableClassifier.isSystemProtectedBundle("com.apple.SecurityAgent") &&
        AXEditableClassifier.isSystemProtectedBundle("com.apple.LocalAuthentication.UIAgent") &&
        !AXEditableClassifier.isSystemProtectedBundle("com.apple.Safari"),
        "System-protected privileged auth agents are distinguished from regular apps"
    )
    var scrub2D = KeyTracking()
    scrub2D.begin(.space, x: 100, y: 100)
    let move2D = scrub2D.scrub2D(CGPoint(x: 126, y: 74))
    expect(move2D.dx == 2 && move2D.dy == -1 && scrub2D.end() == nil, "2D spacebar scrub moves cursor horizontally and vertically")
    return result
}
