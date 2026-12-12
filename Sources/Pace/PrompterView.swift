import AppKit

/// The glass display: big text, the current line held at the reading marker, optional mirror flip.
final class PrompterView: NSView {
    private let state: AppState
    private let storage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    private let container = NSTextContainer(size: NSSize(width: 800, height: CGFloat.greatestFiniteMagnitude))
    private var offset: CGFloat = 0     // content y currently sitting on the reading line
    private var target: CGFloat = 0
    private var animator: Timer?
    private var beatRects: [NSRect] = []    // cached line rect of each beat's first line

    private let readColor = NSColor(white: 0.38, alpha: 1)
    private let directionColor = NSColor(red: 0.99, green: 0.74, blue: 0.02, alpha: 1)   // gold #fcbc04
    private let markerColor = NSColor(red: 0.99, green: 0.74, blue: 0.02, alpha: 0.9)

    init(state: AppState) {
        self.state = state
        super.init(frame: .zero)
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// Gutter that holds the beat numbers and reading-line arrows, just outside the text column.
    private var gutter: CGFloat { max(40, bounds.width * 0.07) }
    /// Space from the window edge to the text column, equal on both sides so the column stays centered.
    private var margin: CGFloat { max(gutter, bounds.width * (1 - CGFloat(state.lineWidth)) / 2) }
    private var markerY: CGFloat { bounds.height * CGFloat(state.marker) }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    /// Re-wrap the text to the current column width, holding the reading position.
    func relayout() {
        container.size = NSSize(width: max(100, bounds.width - 2 * margin), height: .greatestFiniteMagnitude)
        beatRects = []
        updateTarget(snap: true)
    }

    // MARK: - Content

    func rebuild() {
        let size = CGFloat(state.fontSize)
        let para = NSMutableParagraphStyle()
        para.lineHeightMultiple = 1.08
        para.paragraphSpacing = size * 0.9
        switch state.align {
        case "center": para.alignment = .center
        case "right": para.alignment = .right
        default: para.alignment = .left
        }
        let body = NSFont.systemFont(ofSize: size, weight: .semibold)
        let text = NSMutableAttributedString(string: state.script.fullText, attributes: [
            .font: body, .foregroundColor: NSColor.white, .paragraphStyle: para,
        ])
        // Stage directions: smaller, italic, gold. Never waited on.
        let small = NSFont.systemFont(ofSize: size * 0.6, weight: .regular)
        let italic = NSFontManager.shared.convert(small, toHaveTrait: .italicFontMask)
        for beat in state.script.beats {
            for token in beat.tokens where token.kind == .direction {
                text.addAttributes([.font: italic, .foregroundColor: directionColor], range: token.range)
            }
        }
        storage.setAttributedString(text)
        beatRects = []
        progressChanged(snap: true)
    }

    func progressChanged(snap: Bool = false) {
        let all = NSRange(location: 0, length: storage.length)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
        layoutManager.removeTemporaryAttribute(.underlineStyle, forCharacterRange: all)
        let readEnd = min(state.readCharEnd, storage.length)
        if readEnd > 0 {
            layoutManager.addTemporaryAttribute(.foregroundColor, value: readColor,
                                                forCharacterRange: NSRange(location: 0, length: readEnd))
        }
        if let next = state.nextWordRange, NSMaxRange(next) <= storage.length, state.pos > 0 {
            layoutManager.addTemporaryAttributes([.underlineStyle: NSUnderlineStyle.thick.rawValue,
                                                  .underlineColor: markerColor], forCharacterRange: next)
        }
        updateTarget(snap: snap)
        needsDisplay = true
    }

    private func lineRect(forChar location: Int) -> NSRect {
        guard storage.length > 0 else { return .zero }
        layoutManager.ensureLayout(for: container)
        let glyph = layoutManager.glyphIndexForCharacter(at: min(location, storage.length - 1))
        return layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
    }

    private func updateTarget(snap: Bool) {
        target = storage.length > 0 ? lineRect(forChar: state.focusCharLocation).midY : 0
        if snap { offset = target } else if target != offset { startAnimating() }
        needsDisplay = true
    }

    /// The 60 fps glide only runs while the text is actually moving.
    private func startAnimating() {
        guard animator == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        RunLoop.main.add(timer, forMode: .common)
        animator = timer
    }

    private func step() {
        let diff = target - offset
        guard diff != 0 else {
            animator?.invalidate()
            animator = nil
            return
        }
        offset = abs(diff) < 0.5 ? target : offset + diff * 0.14
        needsDisplay = true
    }

    /// First spoken word on the line above/below the one holding `pos` (for arrow-key nudges).
    /// Walks the laid-out lines themselves, so the gap after a paragraph can't be mistaken for its last line.
    func spokenIndex(lineDelta: Int, from pos: Int) -> Int? {
        let spoken = state.script.spoken
        guard !spoken.isEmpty, storage.length > 0 else { return nil }
        if lineDelta > 0 && pos >= spoken.count { return nil }
        layoutManager.ensureLayout(for: container)
        let here = layoutManager.glyphIndexForCharacter(at: spoken[min(pos, spoken.count - 1)].range.location)
        var line = NSRange()
        layoutManager.lineFragmentRect(forGlyphAt: here, effectiveRange: &line)
        let glyph: Int
        if lineDelta > 0 {
            guard NSMaxRange(line) < layoutManager.numberOfGlyphs else { return spoken.count }   // already on the last line
            glyph = NSMaxRange(line)
        } else {
            guard line.location > 0 else { return 0 }
            glyph = line.location - 1
        }
        var target = NSRange()
        layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &target)
        let chars = layoutManager.characterRange(forGlyphRange: target, actualGlyphRange: nil)
        return spoken.firstIndex { $0.range.location >= chars.location } ?? spoken.count
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        if state.mirror {
            ctx.translateBy(x: bounds.width, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        }

        let origin = NSPoint(x: margin, y: markerY - offset)
        let visible = NSRect(x: 0, y: offset - markerY, width: container.size.width, height: bounds.height)
        let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: container)
        layoutManager.drawBackground(forGlyphRange: glyphs, at: origin)
        layoutManager.drawGlyphs(forGlyphRange: glyphs, at: origin)

        drawBeatNumbers(origin: origin)
        drawMarker()
        if state.script.beats.isEmpty { drawEmptyHint() }   // inside the flip, so it reads right through the glass
        ctx.restoreGState()

        if state.listening { drawTally() }
    }

    /// Thin glowing red bar along the top edge while Pace is listening (like a camera tally light).
    private func drawTally() {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        let red = NSColor(red: 1, green: 0.2, blue: 0.16, alpha: 1)
        ctx.setShadow(offset: .zero, blur: 14, color: red.cgColor)
        red.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 5).fill()
        ctx.restoreGState()
    }

    private var markerSize: CGFloat { max(12, CGFloat(state.fontSize) * 0.22) }
    private var markerInset: CGFloat { margin - gutter + 6 }

    private func drawMarker() {
        let y = markerY
        let s = markerSize
        NSGraphicsContext.current?.cgContext.setShadow(offset: .zero, blur: s * 0.8, color: markerColor.cgColor)
        markerColor.setFill()
        let inset = markerInset
        for x in [inset, bounds.width - inset] {
            let dir: CGFloat = x < bounds.width / 2 ? 1 : -1
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x, y: y - s))
            path.line(to: NSPoint(x: x + dir * s * 1.3, y: y))
            path.line(to: NSPoint(x: x, y: y + s))
            path.close()
            path.fill()
        }
    }

    private func drawBeatNumbers(origin: NSPoint) {
        if beatRects.count != state.script.beats.count {
            beatRects = state.script.beats.map { lineRect(forChar: $0.range.location) }
        }
        // Numbers sit between the gold arrow's tip and the text, shrinking if a big font leaves too little room.
        let left = markerInset + markerSize * 1.3 + 6
        let right = margin - 6
        let current = state.currentBeat
        for beat in state.script.beats {
            let rect = beatRects[beat.id]
            let y = origin.y + rect.minY
            guard y > -rect.height, y < bounds.height else { continue }
            var size = max(14, CGFloat(state.fontSize) * 0.3)
            let color = beat.id == current ? NSColor(red: 0.373, green: 0.667, blue: 0.961, alpha: 1)   // brand light blue #5faaf5
                : NSColor(red: 0.086, green: 0.4, blue: 0.729, alpha: 1)                          // brand blue #1666ba
            func label() -> NSAttributedString {
                NSAttributedString(string: "\(beat.id + 1)", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium), .foregroundColor: color])
            }
            var text = label()
            if text.size().width > right - left, right - left > 0 {
                size = max(9, size * (right - left) / text.size().width)
                text = label()
            }
            let w = text.size().width
            let x = min(max(left, margin - gutter + gutter * 0.55 - w / 2), right - w)
            text.draw(at: NSPoint(x: max(4, x), y: y + (rect.height - text.size().height) / 2))
        }
    }

    private func drawEmptyHint() {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 36, weight: .medium),
            .foregroundColor: NSColor(white: 0.5, alpha: 1),
        ]
        let hint = NSAttributedString(string: "Open a script in the Better Pace control window", attributes: attrs)
        let sz = hint.size()
        hint.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2))
    }
}
