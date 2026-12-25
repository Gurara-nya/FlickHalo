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
    return result
}
