import AppKit

@MainActor
private enum KeyPaintCache {
    struct SymbolKey: Hashable {
        let name: String
        let sizeTenths: Int
        let darkTone: Bool
        let inverted: Bool
        let secondary: Bool
    }

    static let centeredStyle: NSMutableParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingMiddle
        return style
    }()

    static var symbols = [SymbolKey: NSImage]()
    static var fonts = [Int: NSFont]()

    static func font(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let weightBucket: Int = weight == .semibold ? 2 : (weight == .medium ? 1 : 0)
        let key = Int((size * 10).rounded()) * 4 + weightBucket
        if let cached = fonts[key] { return cached }
        let created = NSFont.systemFont(ofSize: size, weight: weight)
        if fonts.count > 64 { fonts.removeAll() }
        fonts[key] = created
        return created
    }

    static func symbol(_ name: String, size: CGFloat, color: NSColor, dark: Bool, inverted: Bool, secondary: Bool) -> NSImage? {
        let key = SymbolKey(
            name: name,
            sizeTenths: Int((size * 10).rounded()),
            darkTone: dark,
            inverted: inverted,
            secondary: secondary
        )
        if let cached = symbols[key] { return cached }
        guard let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
                .applying(.init(paletteColors: [color]))) else { return nil }
        if symbols.count > 128 { symbols.removeAll() }
        symbols[key] = icon
        return icon
    }
}

extension KeySurface {
    private var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    private var strong: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    private var quiet: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var compact: Bool { bounds.width < 710 }
    private var ink: NSColor { .labelColor }
    private var bodyFont: CGFloat { min(30, max(20, (bounds.height - KeyboardLayout.top(bounds.size)) / 12.5)) }

    private func surfaceBackgroundColor(solid: Bool) -> NSColor {
        if solid || strong {
            return NSColor(white: dark ? 0.13 : 0.88, alpha: 1)
        }
        if RenderPerformance.preferLightweightBackdrop {
            return NSColor(white: dark ? 0.12 : 0.92, alpha: dark ? 0.90 : 0.93)
        }
        return NSColor(white: dark ? 0.13 : 0.88, alpha: dark ? 0.29 : 0.32)
    }

    private func renderRestingImage(rows: [KeyCell], bottom: CGFloat, solid: Bool, scale: CGFloat) -> CGImage? {
        let pixelW = max(1, Int((bounds.width * scale).rounded()))
        let pixelH = max(1, Int((bounds.height * scale).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }

        // Flip context to match KeySurface.isFlipped == true.
        ctx.translateBy(x: 0, y: CGFloat(pixelH))
        ctx.scaleBy(x: scale, y: -scale)

        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        effectiveAppearance.performAsCurrentDrawingAppearance {
            rounded(bounds, radius: 23, color: surfaceBackgroundColor(solid: solid),
                    stroke: NSColor.white.withAlphaComponent(dark ? 0.18 : 0.38))
            let handle = KeyboardLayout.handle(bounds.size)
            rounded(CGRect(x: bounds.midX - 25, y: handle * 0.5, width: 50, height: 4), radius: 2,
                    color: ink.withAlphaComponent(0.28))
            for cell in rows where cell.face != .space && ((!expanded && !symbolDrawer) || cell.rect.minY >= bottom) {
                paintKey(cell, amount: 0)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    private func cachedRestingImage(rows: [KeyCell], bottom: CGFloat) -> CGImage? {
        let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let cacheKey = SurfaceCacheKey(
            width: Int(bounds.width.rounded()),
            height: Int(bounds.height.rounded()),
            scale: Int((scale * 10).rounded()),
            page: page,
            split: split,
            language: language,
            shifted: shifted,
            caps: modifiers.caps,
            command: command,
            dark: dark,
            strong: strong,
            solid: solid,
            expanded: expanded,
            symbolDrawer: symbolDrawer,
            secureMode: secureMode,
            keyFlicks: keyFlicks
        )
        if let restingCache, restingCache.key == cacheKey {
            return restingCache.image
        }
        guard let image = renderRestingImage(rows: rows, bottom: bottom, solid: solid, scale: scale) else { return nil }
        restingCache = (cacheKey, image)
        return image
    }

    func paint(in dirtyRect: NSRect) {
        let rows = cachedKeys()
        guard let bottom = rows.last?.rect.minY else { return }

        if let image = cachedRestingImage(rows: rows, bottom: bottom),
           let cg = NSGraphicsContext.current?.cgContext {
            cg.saveGState()
            cg.translateBy(x: 0, y: bounds.height)
            cg.scaleBy(x: 1, y: -1)
            cg.draw(image, in: bounds)
            cg.restoreGState()
        } else {
            let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            rounded(bounds, radius: 23, color: surfaceBackgroundColor(solid: solid),
                    stroke: .white.withAlphaComponent(0.24))
            let handle = KeyboardLayout.handle(bounds.size)
            rounded(CGRect(x: bounds.midX - 25, y: handle * 0.5, width: 50, height: 4), radius: 2,
                    color: ink.withAlphaComponent(0.28))
            for cell in rows where cell.face != .space && ((!expanded && !symbolDrawer) || cell.rect.minY >= bottom) {
                paintKey(cell, amount: 0)
            }
        }

        let headerLimit = (expanded || symbolDrawer) ? bottom : KeyboardLayout.top(bounds.size)
        if dirtyRect.minY < headerLimit || toolbarCells.isEmpty {
            toolbarCells = []
            if symbolDrawer {
                drawSymbolDrawer(bottom: bottom)
            } else if composition.raw.isEmpty {
                toolbar()
            } else {
                candidates(bottom: bottom)
            }
        }

        // Space is the only key whose label changes during composition or
        // cursor scrubbing. Keep it out of the large resting bitmap.
        for cell in rows where cell.face == .space && cell.rect.intersects(dirtyRect) {
            paintKey(cell, amount: pressure(.space))
        }

        if touch.current != nil || !released.isEmpty {
            let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            let bg = surfaceBackgroundColor(solid: solid)
            for cell in rows where cell.face != .space && ((!expanded && !symbolDrawer) || cell.rect.minY >= bottom) && cell.rect.intersects(dirtyRect) {
                let amount = pressure(cell.face)
                if amount > 0.001 {
                    // Clear resting key slot before drawing depressed key offset.
                    bg.setFill()
                    cell.rect.fill()
                    paintKey(cell, amount: amount)
                }
            }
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
        let font = KeyPaintCache.font(size: size, weight: weight)
        let attr: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color ?? ink,
            .paragraphStyle: KeyPaintCache.centeredStyle
        ]
        let height = (string as NSString).size(withAttributes: attr).height
        (string as NSString).draw(in: CGRect(x: rect.minX + 2, y: rect.midY - height / 2, width: max(1, rect.width - 4),
                                          height: height + 2), withAttributes: attr)
    }

    private func symbol(_ name: String, rect: CGRect, size: CGFloat, color: NSColor? = nil, inverted: Bool = false, secondary: Bool = false) {
        guard let icon = KeyPaintCache.symbol(name, size: size, color: color ?? ink,
                                              dark: dark, inverted: inverted, secondary: secondary) else { return }
        let scale = min(1, min((rect.width - 7) / icon.size.width, (rect.height - 5) / icon.size.height))
        let w = icon.size.width * scale, h = icon.size.height * scale
        icon.draw(in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h),
                  from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func pressure(_ face: KeyFace) -> CGFloat {
        if touch.current == face { return 1 }
        if let time = released[face] { return pow(max(0, 1 - (CACurrentMediaTime() - time) / 0.11), 2) }
        return 0
    }

    private func paintKey(_ cell: KeyCell, amount: CGFloat) {
        let face = cell.face
        let offset = quiet ? 0 : amount * 1.35
        let rect = cell.rect.insetBy(dx: 3 + offset, dy: 3 + offset * 0.5).offsetBy(dx: 0, dy: offset)
        let radius = min(14, rect.height * 0.207)
        let isFlickActive = amount > 0 && touch.current == face && activeFlick != nil
        let selected = face == .enter || (face == .command && command) || (face == .shift && shifted) || isFlickActive
        let base = NSColor(white: dark ? (face.light ? 0.36 : 0.23) : (face.light ? 1.0 : 0.78),
                           alpha: strong ? 1 : (RenderPerformance.preferLightweightBackdrop ? (face.light ? 0.96 : 0.90) : (face.light ? 0.78 : 0.66)))
        let fill = selected ? NSColor(white: dark ? 0.92 : 0.18, alpha: 0.97) : base
        let color: NSColor = selected ? (dark ? .black : .white) : ink
        let outline = strong ? ink : NSColor.white.withAlphaComponent(dark ? 0.14 : 0.5)
        rounded(rect.offsetBy(dx: 0, dy: 1.2), radius: radius, color: .black.withAlphaComponent(0.16))
        rounded(rect, radius: radius, color: amount > 0 && !isFlickActive ? (fill.blended(withFraction: amount * 0.30, of: color) ?? fill) : fill, stroke: outline)
        if !strong && !RenderPerformance.preferLightweightBackdrop {
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            let gleam = NSGradient(starting: .white.withAlphaComponent(dark ? 0.08 : 0.23),
                                   ending: .white.withAlphaComponent(0))
            gleam?.draw(in: path, angle: 90)
        }
        let effectiveChinese = language == .chinese && !secureMode
        let flickLegend = (keyFlicks && page == 0) ? KeyboardLayout.flickGlyph(for: face, chinese: effectiveChinese) : nil
        let label: String
        var system = false
        var point = bodyFont * (compact ? 0.77 : 0.82)
        switch face {
        case .glyph(let g):
            if isFlickActive, let flick = activeFlick {
                label = flick
                point = bodyFont
            } else {
                label = g
                point = bodyFont
            }
        case .shift: system = true; label = modifiers.caps ? "capslock.fill" : (shifted ? "shift.fill" : "shift")
        case .command: system = true; label = "command"
        case .enter: system = true; label = "return"
        case .erase: system = true; label = "delete.left"
        case .left: system = true; label = "arrow.left"
        case .right: system = true; label = "arrow.right"
        case .hide: system = true; label = "keyboard.chevron.compact.down"
        case .numbers: label = (page == 0 && !symbolDrawer) ? "123" : "ABC"
        case .symbols: label = page == 1 ? "#+=" : "123"
        case .language:
            if secureMode { label = "EN" }
            else { label = language == .chinese ? "中 / 英" : (language == .system ? "系统" : "EN / 中") }
            point = compact ? 13 : 16
        case .space:
            label = touch.scrubbed ? "←   移动光标   →" :
                (effectiveChinese ? (composition.raw.isEmpty ? "空　格" : "选　词") : "space")
            point = compact ? 15 : 17
        default: return
        }
        if system {
            symbol(label, rect: rect, size: point, color: color, inverted: selected)
        } else {
            let primaryRect = (flickLegend != nil && !isFlickActive && rect.height >= 44)
                ? CGRect(x: rect.minX, y: rect.minY + rect.height * 0.11, width: rect.width, height: rect.height * 0.89)
                : rect
            text(label, rect: primaryRect, size: point, weight: (isFlickActive || !face.light) ? .semibold : .regular, color: color)
            if let flickLegend, !isFlickActive, rect.height >= 44, rect.width >= 40 {
                let subSize = max(9.5, min(12.5, rect.height * 0.21))
                let subRect = CGRect(x: rect.minX + 3, y: rect.minY + 2, width: rect.width - 7, height: subSize + 4)
                let subFont = KeyPaintCache.font(size: subSize, weight: .medium)
                let style = NSMutableParagraphStyle()
                style.alignment = .right
                let attr: [NSAttributedString.Key: Any] = [
                    .font: subFont,
                    .foregroundColor: color.withAlphaComponent(dark ? 0.50 : 0.44),
                    .paragraphStyle: style
                ]
                (flickLegend as NSString).draw(in: subRect, withAttributes: attr)
            }
        }
    }

    private func tool(_ face: KeyFace, _ icon: String, x: CGFloat, width: CGFloat = 46) {
        let rect = CGRect(x: x, y: KeyboardLayout.handle(bounds.size), width: width, height: KeyboardLayout.toolbar(bounds.size))
        toolbarCells.append(.init(face: face, rect: rect))
        rounded(rect.insetBy(dx: 3, dy: 4), radius: 12, color: ink.withAlphaComponent(pressure(face) * 0.18))
        symbol(icon, rect: rect, size: compact ? 16 : 18)
    }

    private func toolText(_ face: KeyFace, _ title: String, x: CGFloat, width: CGFloat) {
        let rect = CGRect(x: x, y: KeyboardLayout.handle(bounds.size), width: width, height: KeyboardLayout.toolbar(bounds.size))
        toolbarCells.append(.init(face: face, rect: rect))
        rounded(rect.insetBy(dx: 2, dy: 5), radius: 11,
                color: ink.withAlphaComponent(0.06 + pressure(face) * 0.18),
                stroke: .white.withAlphaComponent(0.10))
        text(title, rect: rect, size: compact ? 12.5 : 13.5, weight: .medium, color: ink.withAlphaComponent(0.86))
    }

    private func toolbar() {
        let w = bounds.width
        let y = KeyboardLayout.handle(bounds.size)
        let h = KeyboardLayout.toolbar(bounds.size)
        let slot: CGFloat = compact ? 44 : 46
        var leftItems: [(KeyFace, String)] = [(.undo, "arrow.uturn.backward")]
        if w > 520 { leftItems.append((.redo, "arrow.uturn.forward")) }
        if w > 600 { leftItems.append((.copy, "doc.on.doc")) }
        leftItems.append((.paste, "doc.on.clipboard"))

        var rightItems: [(KeyFace, String)] = [
            (.symbolDrawer, "face.smiling"),
            (.tools, "command.square")
        ]
        if secureMode {
            rightItems.append((.systemKeyboard, "accessibility"))
        } else {
            rightItems.append((.microphone, "mic"))
        }
        rightItems.append((.float, floating ? "rectangle.bottomthird.inset.filled" : "rectangle.inset.filled"))

        let leftW = CGFloat(leftItems.count) * slot
        let rightW = CGFloat(rightItems.count) * slot
        for r in [CGRect(x: 12, y: y + 2, width: leftW, height: h - 4),
                  CGRect(x: w - 12 - rightW, y: y + 2, width: rightW, height: h - 4)] {
            rounded(r, radius: r.height / 2, color: ink.withAlphaComponent(0.055), stroke: .white.withAlphaComponent(0.12))
        }
        for (idx, item) in leftItems.enumerated() {
            tool(item.0, item.1, x: 12 + CGFloat(idx) * slot, width: slot)
        }
        let rightStart = w - 12 - rightW
        for (idx, item) in rightItems.enumerated() {
            tool(item.0, item.1, x: rightStart + CGFloat(idx) * slot, width: slot)
        }

        var centerLeft = 12 + leftW + 8
        var centerRight = rightStart - 8
        // On wider keyboards, expose Esc / Tab / Select-All directly in the toolbar for macOS productivity.
        if centerRight - centerLeft > 310 {
            toolText(.escape, "Esc", x: centerLeft, width: 46)
            toolText(.tab, "Tab", x: centerLeft + 50, width: 46)
            centerLeft += 102
            toolText(.selectAll, "全选", x: centerRight - 48, width: 48)
            centerRight -= 54
        }

        let span = min(220, centerRight - centerLeft)
        if span > 56 {
            let rect = CGRect(x: (centerLeft + centerRight - span) / 2, y: y, width: span, height: h)
            toolbarCells.append(.init(face: .mode, rect: rect))
            if secureMode && message.isEmpty {
                rounded(rect.insetBy(dx: 6, dy: 6), radius: (h - 12) / 2,
                        color: NSColor.systemGreen.withAlphaComponent(dark ? 0.22 : 0.16),
                        stroke: NSColor.systemGreen.withAlphaComponent(0.35))
                let label = span > 155 ? "安全直输 · 切系统" : "切系统键盘"
                let gap = CGFloat(label.count) * (compact ? 6.2 : 7.0) + 4
                symbol("lock.fill", rect: CGRect(x: rect.midX - gap - 14, y: rect.minY, width: 16, height: rect.height),
                       size: 11, color: ink.withAlphaComponent(0.86))
                text(label, rect: CGRect(x: rect.minX + 10, y: rect.minY, width: rect.width - 10, height: rect.height),
                     size: compact ? 12.5 : 14, weight: .semibold, color: ink.withAlphaComponent(0.88))
            } else {
                let label = message.isEmpty ? language.rawValue : message
                text(label, rect: rect, size: compact ? 14 : 15.5, weight: .medium, color: ink.withAlphaComponent(0.82))
                if message.isEmpty {
                    let gap = CGFloat(label.count) * (compact ? 7 : 8) + 4
                    symbol("chevron.down", rect: CGRect(x: rect.midX + gap, y: rect.minY, width: 20, height: rect.height),
                           size: 10, color: .secondaryLabelColor, secondary: true)
                }
            }
        }
    }

    private func drawSymbolDrawer(bottom: CGFloat) {
        let w = bounds.width
        let y = KeyboardLayout.handle(bounds.size)
        let h = KeyboardLayout.toolbar(bounds.size)
        let actionBtnW: CGFloat = 44
        let rightControlsW = actionBtnW * 2 + 12
        tool(.erase, "delete.left", x: w - rightControlsW, width: actionBtnW)
        tool(.symbolDrawer, "xmark.circle.fill", x: w - actionBtnW - 10, width: actionBtnW)

        let categories = SymbolCategory.allCases
        let tabsAvail = max(120, w - rightControlsW - 22)
        let tabGap: CGFloat = 5
        let tabW = max(44, (tabsAvail - tabGap * CGFloat(categories.count - 1)) / CGFloat(categories.count))
        for (i, category) in categories.enumerated() {
            let rect = CGRect(x: 12 + CGFloat(i) * (tabW + tabGap), y: y + 4, width: tabW, height: h - 8)
            let face = KeyFace.symbolCategory(category)
            toolbarCells.append(.init(face: face, rect: rect))
            let active = category == symbolCategory
            let fill = active
                ? NSColor(white: dark ? 0.90 : 0.18, alpha: 0.94)
                : ink.withAlphaComponent(0.065 + pressure(face) * 0.16)
            let labelColor: NSColor = active ? (dark ? .black : .white) : ink.withAlphaComponent(0.85)
            rounded(rect, radius: rect.height / 2, color: fill,
                    stroke: active ? nil : .white.withAlphaComponent(0.10))
            text(category.rawValue, rect: rect, size: compact ? 13 : 14.5,
                 weight: active ? .semibold : .medium, color: labelColor)
        }

        candidateViewport = CGRect(x: 10, y: y + h + 4, width: w - 20, height: max(44, bottom - y - h - 8))
        NSGraphicsContext.saveGraphicsState()
        candidateViewport.clip()
        defer { NSGraphicsContext.restoreGraphicsState() }

        let items = KeyboardLayout.symbolItems(for: symbolCategory)
        let isControls = symbolCategory == .controls
        let isEmoji = symbolCategory == .emoji
        let cols: Int
        if isControls {
            cols = max(4, min(8, Int(candidateViewport.width / 82)))
        } else if isEmoji {
            cols = max(7, min(12, Int(candidateViewport.width / 56)))
        } else {
            cols = max(6, min(11, Int(candidateViewport.width / 62)))
        }
        let cellW = candidateViewport.width / CGFloat(cols)
        let cellH: CGFloat = isControls ? max(46, min(58, candidateViewport.height / 3)) : max(44, min(54, candidateViewport.height / 3.4))
        let rowsCount = (items.count + cols - 1) / cols
        scrollMax = max(0, CGFloat(rowsCount) * cellH - candidateViewport.height)

        for (index, item) in items.enumerated() {
            let row = index / cols
            let col = index % cols
            let cellRect = CGRect(
                x: candidateViewport.minX + CGFloat(col) * cellW,
                y: candidateViewport.minY + CGFloat(row) * cellH - scroll,
                width: cellW,
                height: cellH
            )
            guard cellRect.intersects(candidateViewport) else { continue }
            toolbarCells.append(.init(face: item.face, rect: cellRect))
            let card = cellRect.insetBy(dx: 3, dy: 3)
            let p = pressure(item.face)
            let fill = NSColor(white: dark ? 0.28 : 0.98, alpha: strong ? 1 : (dark ? 0.85 : 0.84))
            rounded(card, radius: 11,
                    color: p > 0 ? (fill.blended(withFraction: p * 0.30, of: ink) ?? fill) : fill,
                    stroke: .white.withAlphaComponent(dark ? 0.12 : 0.45))
            if let subtitle = item.subtitle, card.height >= 40 {
                let topRect = CGRect(x: card.minX, y: card.minY + 3, width: card.width, height: card.height * 0.56)
                let subRect = CGRect(x: card.minX, y: card.minY + card.height * 0.56, width: card.width, height: card.height * 0.38)
                text(item.label, rect: topRect, size: isControls ? (compact ? 14 : 15.5) : (compact ? 16 : 18), weight: .medium)
                text(subtitle, rect: subRect, size: compact ? 9.5 : 10.5, weight: .regular, color: .secondaryLabelColor)
            } else {
                let fontSize: CGFloat = isEmoji ? (compact ? 22 : 25) : (item.label.count >= 2 ? (compact ? 15 : 17) : (compact ? 18 : 21))
                text(item.label, rect: card, size: fontSize, weight: .regular)
            }
        }
    }

    private func candidates(bottom: CGFloat) {
        let w = bounds.width
        let y = KeyboardLayout.handle(bounds.size), h = KeyboardLayout.toolbar(bounds.size)
        let preedit = composition.preedit.isEmpty ? composition.raw : composition.preedit
        let preWidth = min(expanded ? w - 118 : w * 0.26, max(86, CGFloat(preedit.count) * 10 + 28))
        text(preedit, rect: CGRect(x: 9, y: y, width: preWidth, height: h), size: compact ? 15 : 17, weight: .medium)
        tool(.cancel, "xmark.circle", x: w - 106)
        tool(.expand, expanded ? "chevron.up" : "chevron.down", x: w - 58)
        let left = preWidth + 16
        if !expanded {
            rounded(CGRect(x: left - 2, y: y + h * 0.25, width: 1, height: h * 0.5), radius: 0.5, color: .separatorColor)
        }
        candidateViewport = expanded ? CGRect(x: 10, y: y + h, width: w - 20, height: bottom - y - h)
            : CGRect(x: left, y: y, width: max(0, w - left - 110), height: h)
        NSGraphicsContext.saveGraphicsState()
        candidateViewport.clip()
        defer { NSGraphicsContext.restoreGraphicsState() }
        var x: CGFloat = 0, row: CGFloat = 0
        let font: CGFloat = compact ? 18 : 21
        let line: CGFloat = expanded ? max(44, min(58, candidateViewport.height / 3)) : h
        for (i, word) in composition.words.enumerated() {
            let width = min(candidateViewport.width, max(51, CGFloat(word.count) * font + 30))
            if expanded && x + width > candidateViewport.width { row += line; x = 0 }
            let rect = CGRect(x: candidateViewport.minX + x - (expanded ? 0 : scroll),
                              y: candidateViewport.minY + row - (expanded ? scroll : 0), width: width, height: line)
            let face = KeyFace.candidate(i, revision)
            if rect.intersects(candidateViewport) {
                toolbarCells.append(.init(face: face, rect: rect))
                rounded(rect.insetBy(dx: 3, dy: 3), radius: 11,
                        color: ink.withAlphaComponent((i == 0 ? 0.10 : 0) + pressure(face) * 0.16))
                text(word, rect: rect, size: font, weight: i == 0 ? .semibold : .regular)
            }
            x += width
        }
        scrollMax = max(0, expanded ? row + line - candidateViewport.height : x - candidateViewport.width)
    }
}
