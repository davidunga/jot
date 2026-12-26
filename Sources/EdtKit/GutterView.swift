import AppKit

/// Line numbers, drawn as a sibling of the scroll view rather than as an
/// `NSRulerView` so the column can be moved to whichever side the text
/// actually starts on.
final class GutterView: NSView {

    weak var pane: EditorPane?
    var theme: Theme = .dark
    var font: NSFont = EditorFont.monospaced(size: 11)
    /// True when the gutter sits on the right, i.e. the document is RTL.
    var isTrailing = false

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    private let horizontalPadding: CGFloat = 10

    var preferredWidth: CGFloat {
        let digits = max(2, String(max(pane?.highlighter.lineIndex.lineCount ?? 1, 1)).count)
        let sample = String(repeating: "8", count: digits)
        let width = (sample as NSString).size(withAttributes: [.font: font]).width
        return ceil(width) + horizontalPadding * 2
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        // See BackgroundView: the dirty rect spans the window, not this view.
        dirtyRect.intersection(bounds).fill()

        // Nor is a view guaranteed to clip its own drawing: the number of a
        // half-scrolled line would be drawn up over the tab strip.
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).addClip()

        guard let pane else { return }
        let textView = pane.textView
        guard let layoutManager = textView.layoutManager,
              let container = textView.textContainer else { return }

        let visible = pane.scrollView.contentView.bounds
        let inset = textView.textContainerOrigin
        let index = pane.highlighter.lineIndex
        let text = textView.string as NSString
        let caretLine = index.lineNumber(at: min(textView.selectedRange().location, text.length))

        let normal: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: theme.gutterForeground
        ]
        let active: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: theme.gutterActiveForeground
        ]

        let glyphRange = layoutManager.glyphRange(forBoundingRect: visible, in: container)
        if glyphRange.length > 0 {
            layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { rect, _, _, fragmentGlyphs, _ in
                let characters = layoutManager.characterRange(forGlyphRange: fragmentGlyphs,
                                                              actualGlyphRange: nil)
                let line = index.lineNumber(at: characters.location)
                // Skip soft-wrap continuation fragments: only the fragment that
                // starts a logical line gets a number.
                guard line < index.lineCount, index.starts[line] == characters.location else { return }
                let y = rect.minY + inset.y - visible.origin.y
                self.drawNumber(line + 1,
                                y: y,
                                height: rect.height,
                                attributes: line == caretLine ? active : normal)
            }
        }

        // The empty line after a trailing newline has no glyphs of its own.
        let extra = layoutManager.extraLineFragmentRect
        if extra.height > 0 {
            let y = extra.minY + inset.y - visible.origin.y
            if y < bounds.height {
                let line = max(index.lineCount - 1, 0)
                drawNumber(line + 1,
                           y: y,
                           height: extra.height,
                           attributes: line == caretLine ? active : normal)
            }
        }
    }

    private func drawNumber(_ number: Int, y: CGFloat, height: CGFloat,
                            attributes: [NSAttributedString.Key: Any]) {
        guard y + height >= 0, y <= bounds.height else { return }
        let label = String(number) as NSString
        let size = label.size(withAttributes: attributes)
        // Numbers hug the edge nearest the text so the eye stays close to the
        // start of the line, whichever side that is.
        let x = isTrailing ? horizontalPadding : bounds.width - horizontalPadding - size.width
        let baselineNudge = (height - size.height) / 2
        label.draw(at: NSPoint(x: x, y: y + max(0, baselineNudge)), withAttributes: attributes)
    }
}
