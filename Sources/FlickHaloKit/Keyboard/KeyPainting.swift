import AppKit

extension KeySurface {
    private var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    private var strong: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    private var quiet: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var compact: Bool { bounds.width < 710 }
    private var ink: NSColor { .labelColor }
    private var bodyFont: CGFloat { min(30, max(20, (bounds.height - KeyboardLayout.top(bounds.size)) / 12.5)) }

    func paint() {
        let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        rounded(bounds, radius: 23, color: NSColor(white: dark ? 0.13 : 0.88,
                alpha: solid || strong ? 1 : (dark ? 0.29 : 0.32)), stroke: .white.withAlphaComponent(0.24))
        let handle = KeyboardLayout.handle(bounds.size)
        rounded(CGRect(x: bounds.midX-25, y: handle * 0.5, width: 50, height: 4), radius: 2,
                color: ink.withAlphaComponent(0.28))
        let rows = KeyboardLayout.keys(size: bounds.size, page: page, chinese: language == .chinese, shifted: shifted)
        cells = []
        let bottom = rows.last!.rect.minY
        if composition.raw.isEmpty { toolbar() } else { candidates(bottom: bottom) }
        for cell in rows where !expanded || cell.rect.minY >= bottom {
            cells.append(cell)
            key(cell)
        }
    }

    private func rounded(_ rect: CGRect, radius: CGFloat, color: NSColor, stroke: NSColor? = nil) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        color.setFill()
        path.fill()
        if let stroke {
            stroke.setStroke()
            path.lineWidth = strong ? 1.4 : 0.7
            path.stroke()
        }
    }

    private func text(_ string: String, rect: CGRect, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor? = nil) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingMiddle
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let attr: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color ?? ink, .paragraphStyle: style]
        let height = (string as NSString).size(withAttributes: attr).height
        (string as NSString).draw(in: CGRect(x: rect.minX + 2, y: rect.midY - height / 2, width: max(1,rect.width-4),
                                          height: height + 2), withAttributes: attr)
    }

    private func symbol(_ name: String, rect: CGRect, size: CGFloat, color: NSColor? = nil) {
        guard let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
                .applying(.init(paletteColors: [color ?? ink]))) else { return }
        let scale = min(1, min((rect.width-7)/icon.size.width, (rect.height-5)/icon.size.height))
        let w = icon.size.width * scale, h = icon.size.height * scale
        icon.draw(in: CGRect(x: rect.midX-w/2, y: rect.midY-h/2, width: w, height: h),
                  from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func pressure(_ face: KeyFace) -> CGFloat {
        if touch.current == face { return 1 }
        if let time = released[face] { return pow(max(0, 1 - (CACurrentMediaTime() - time)/0.11), 2) }
        return 0
    }

    private func key(_ cell: KeyCell) {
        let face = cell.face, amount = pressure(face)
        let offset = quiet ? 0 : amount * 1.35
        let rect = cell.rect.insetBy(dx: 3 + offset, dy: 3 + offset * 0.5).offsetBy(dx: 0, dy: offset)
        let radius = min(14, rect.height * 0.207)
        let selected = face == .enter || (face == .command && command) || (face == .shift && shifted)
        let base = NSColor(white: dark ? (face.light ? 0.40 : 0.245) : (face.light ? 1.0 : 0.71),
                           alpha: strong ? 1 : (face.light ? 0.78 : 0.66))
        let fill = selected ? NSColor(white: dark ? 0.92 : 0.18, alpha: 0.97) : base
        let color: NSColor = selected ? (dark ? .black : .white) : ink
        let outline = strong ? ink : NSColor.white.withAlphaComponent(dark ? 0.14 : 0.5)
        rounded(rect.offsetBy(dx: 0, dy: 1.2), radius: radius, color: .black.withAlphaComponent(0.16))
        rounded(rect, radius: radius, color: fill.blended(withFraction: amount * 0.30, of: color) ?? fill, stroke: outline)
        if !strong {
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            let gleam = NSGradient(starting: .white.withAlphaComponent(dark ? 0.08 : 0.23),
                                   ending: .white.withAlphaComponent(0))
            gleam?.draw(in: path, angle: 90)
        }
        let label: String
        var system = false
        var point = bodyFont * (compact ? 0.77 : 0.82)
        switch face {
        case .glyph(let g): label = g; point = bodyFont
        case .shift: system = true; label = modifiers.caps ? "capslock.fill" : (shifted ? "shift.fill" : "shift")
        case .command: system = true; label = "command"
        case .enter: system = true; label = "return"
        case .erase: system = true; label = "delete.left"
        case .left: system = true; label = "arrow.left"
        case .right: system = true; label = "arrow.right"
        case .hide: system = true; label = "keyboard.chevron.compact.down"
        case .numbers: label = page == 0 ? "123" : "ABC"
        case .symbols: label = page == 1 ? "#+=" : "123"
        case .language: label = language == .chinese ? "中 / 英" : (language == .system ? "系统" : "EN / 中"); point = compact ? 13 : 16
        case .space:
            label = touch.scrubbed ? "←   移动光标   →" :
                (language == .chinese ? (composition.raw.isEmpty ? "空　格" : "选　词") : "space")
            point = compact ? 15 : 17
        default: return
        }
        if system { symbol(label, rect: rect, size: point, color: color) }
        else { text(label, rect: rect, size: point, weight: face.light ? .regular : .medium, color: color) }
    }

    private func tool(_ face: KeyFace, _ icon: String, x: CGFloat, width: CGFloat = 48) {
        let rect = CGRect(x: x, y: KeyboardLayout.handle(bounds.size), width: width, height: KeyboardLayout.toolbar(bounds.size))
        cells.append(.init(face: face, rect: rect))
        rounded(rect.insetBy(dx: 3, dy: 4), radius: 12, color: ink.withAlphaComponent(pressure(face) * 0.18))
        symbol(icon, rect: rect, size: compact ? 16 : 18)
    }

    private func toolbar() {
        let w = bounds.width
        let y = KeyboardLayout.handle(bounds.size)
        let h = KeyboardLayout.toolbar(bounds.size)
        for r in [CGRect(x: 12,y: y+2, width: w > 465 ? 144 : 96,height: h-4),
                  CGRect(x: w-156, y: y+2, width: 144, height: h-4)] {
            rounded(r, radius: r.height/2, color: ink.withAlphaComponent(0.055), stroke: .white.withAlphaComponent(0.12))
        }
        tool(.undo, "arrow.uturn.backward", x: 12)
        if w > 465 { tool(.redo, "arrow.uturn.forward", x: 60) }
        tool(.paste, "doc.on.clipboard", x: w > 465 ? 108 : 60)
        tool(.tools, "command.square", x: w-156)
        tool(.microphone, "mic", x: w-108)
        tool(.float, floating ? "rectangle.bottomthird.inset.filled" : "rectangle.inset.filled", x: w-60)
        let span = min(250, w-320)
        if span > 50 {
            let rect = CGRect(x: (w-span)/2, y: KeyboardLayout.handle(bounds.size), width: span,
                              height: KeyboardLayout.toolbar(bounds.size))
            cells.append(.init(face: .mode, rect: rect))
            let label = message.isEmpty ? language.rawValue : message
            text(label, rect: rect, size: compact ? 14 : 16, weight: .medium, color: ink.withAlphaComponent(0.80))
            if message.isEmpty {
                let gap = CGFloat(label.count) * (compact ? 7 : 8) + 4
                symbol("chevron.down", rect: CGRect(x: rect.midX + gap, y: rect.minY, width: 20, height: rect.height),
                       size: 10, color: .secondaryLabelColor)
            }
        }
    }

    private func candidates(bottom: CGFloat) {
        let w = bounds.width
        let y = KeyboardLayout.handle(bounds.size), h = KeyboardLayout.toolbar(bounds.size)
        let preedit = composition.preedit.isEmpty ? composition.raw : composition.preedit
        let preWidth = min(expanded ? w-118 : w * 0.26, max(86, CGFloat(preedit.count)*10 + 28))
        text(preedit, rect: CGRect(x: 9, y: y, width: preWidth, height: h), size: compact ? 15 : 17, weight: .medium)
        tool(.cancel, "xmark.circle", x: w-106)
        tool(.expand, expanded ? "chevron.up" : "chevron.down", x: w-58)
        let left = preWidth + 16
        if !expanded {
            rounded(CGRect(x: left-2, y: y+h*0.25, width: 1, height: h*0.5), radius: 0.5, color: .separatorColor)
        }
        candidateViewport = expanded ? CGRect(x: 10, y: y+h, width: w-20, height: bottom-y-h)
            : CGRect(x: left, y: y, width: max(0, w-left-110), height: h)
        NSGraphicsContext.saveGraphicsState()
        candidateViewport.clip()
        defer { NSGraphicsContext.restoreGraphicsState() }
        var x: CGFloat = 0, row: CGFloat = 0
        let font: CGFloat = compact ? 18 : 21
        let line: CGFloat = expanded ? max(44, min(58, candidateViewport.height/3)) : h
        for (i, word) in composition.words.enumerated() {
            let width = min(candidateViewport.width, max(51, CGFloat(word.count) * font + 30))
            if expanded && x + width > candidateViewport.width { row += line; x = 0 }
            let rect = CGRect(x: candidateViewport.minX + x - (expanded ? 0 : scroll),
                              y: candidateViewport.minY + row - (expanded ? scroll : 0), width: width, height: line)
            let face = KeyFace.candidate(i, revision)
            if rect.intersects(candidateViewport) {
                cells.append(.init(face: face, rect: rect))
                rounded(rect.insetBy(dx: 3, dy: 3), radius: 11,
                        color: ink.withAlphaComponent((i == 0 ? 0.10 : 0) + pressure(face) * 0.16))
                text(word, rect: rect, size: font, weight: i == 0 ? .semibold : .regular)
            }
            x += width
        }
        scrollMax = max(0, expanded ? row + line - candidateViewport.height : x - candidateViewport.width)
    }
}
