import AppKit

/// Draws markers for characters that occupy no space but change how text is
/// laid out or shaped. In an editor that takes RTL seriously these are not a
/// curiosity: an unpaired RLE or a stray ZWJ is invisible in every other tool
/// and will happily reorder a line of source behind your back.
final class EditorLayoutManager: NSLayoutManager {

    /// A character worth flagging. `isDirectional` separates the explicit bidi
    /// controls — which reorder text — from merely invisible characters such as
    /// zero-width joiners and non-breaking spaces.
    struct InvisibleMark: Equatable {
        var index: Int
        var isDirectional: Bool
    }

    var markerColor: NSColor = .systemRed
    var subtleMarkerColor: NSColor = .systemGray
    var showsInvisibleMarks = true
    /// Width of one character in the editor's monospaced face.
    var characterAdvance: CGFloat = 0

    /// The stub that stands in for a selected line break, as a share of one
    /// character. A break is not a character and should not be highlighted as
    /// though it were one; this is a sliver, wide enough that a selected blank
    /// line still shows something and narrow enough that nobody mistakes it
    /// for a trailing space.
    static let breakStubShare: CGFloat = 0.3

    /// Width of that stub for the current face.
    var breakStubWidth: CGFloat { characterAdvance * Self.breakStubShare }

    /// Marking policy, kept separate from drawing so it can be tested and so it
    /// applies uniformly — a control hidden inside a string literal or a
    /// comment is exactly the case that matters, and the tokenizer treats those
    /// spans as opaque.
    static func invisibleMarks(in text: NSString, range: NSRange) -> [InvisibleMark] {
        let clamped = NSRange(location: max(0, range.location),
                              length: min(range.length, max(0, text.length - range.location)))
        guard clamped.length > 0 else { return [] }

        var buffer = [unichar](repeating: 0, count: clamped.length)
        text.getCharacters(&buffer, range: clamped)

        var marks: [InvisibleMark] = []
        for offset in 0..<clamped.length {
            let unit = UInt32(buffer[offset])
            guard unit >= 0x00A0 else { continue }
            if BiDi.isControl(unit) {
                marks.append(InvisibleMark(index: clamped.location + offset, isDirectional: true))
            } else if unit == 0x00A0 || unit == 0x200B || unit == 0x200C
                        || unit == 0x200D || unit == 0xFEFF {
                marks.append(InvisibleMark(index: clamped.location + offset, isDirectional: false))
            }
        }
        return marks
    }

    /// Enough to take the hard edge off the selection without it reading as a
    /// column of separate pills.
    private static let cornerRadius: CGFloat = 3

    /// Cocoa fills a selected line out to the trailing edge of the text
    /// container. In a document that does not wrap that container is ten
    /// million points wide, so every fully selected line reads as a solid band
    /// across the window rather than as selected text. Each fill is trimmed
    /// here to the run of text its line actually holds — plus, on a line whose
    /// break is itself inside the selection, a sliver standing in for that
    /// break, without which a blank line in the middle of a selection would
    /// show nothing at all.
    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<NSRect>,
                                          count rectCount: Int,
                                          forCharacterRange charRange: NSRange,
                                          color: NSColor) {
        let incoming = (0..<rectCount).map { rectArray[$0] }
        guard let fills = selectionFills(in: incoming, forCharacterRange: charRange) else {
            super.fillBackgroundRectArray(rectArray, count: rectCount,
                                          forCharacterRange: charRange, color: color)
            return
        }

        color.set()
        for fill in fills {
            let radius = min(Self.cornerRadius, fill.width / 2, fill.height / 2)
            NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
        }
    }

    /// The trimmed rectangles a selection fill actually covers, in the text
    /// view's coordinates. Kept apart from the drawing, like `invisibleMarks`,
    /// because this is the half with a rule in it. Nil where there is nothing
    /// to trim against and Cocoa's own fill should stand.
    func selectionFills(in rects: [NSRect], forCharacterRange charRange: NSRange) -> [NSRect]? {
        guard let textView = firstTextView, let storage = textStorage else { return nil }

        // The incoming rectangles are in the view's coordinates; line fragments
        // are in the container's.
        let origin = textView.textContainerOrigin
        let padding = textView.textContainer?.lineFragmentPadding ?? 0
        let glyphs = glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
        let text = storage.string as NSString

        // Per line: the full-height band it occupies, and the horizontal span
        // its text runs across.
        var lines: [(band: NSRect, text: NSRect)] = []

        enumerateLineFragments(forGlyphRange: glyphs) { [unowned self] fragment, used, _, range, _ in
            let characters = self.characterRange(forGlyphRange: range, actualGlyphRange: nil)
            // The used rect carries the container's padding on either side of
            // the glyphs; the text itself runs between them.
            var span = used.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: padding, dy: 0)
            span.size.width = max(0, span.width)
            if self.isBreakSelected(characters, in: text, selection: charRange) {
                // The stub belongs on the side the line ends on.
                if self.isRightToLeft(characterAt: characters.location) {
                    span.origin.x -= self.breakStubWidth
                }
                span.size.width += self.breakStubWidth
            }
            lines.append((fragment.offsetBy(dx: origin.x, dy: origin.y), span))
        }

        var fills: [NSRect] = []
        for rect in rects {
            for line in lines {
                // Vertical extent from the line, horizontal from its text —
                // one fill rectangle can span several lines at once.
                let band = rect.intersection(line.band)
                guard !band.isEmpty else { continue }
                let piece = band.intersection(NSRect(x: line.text.minX, y: band.minY,
                                                     width: line.text.width, height: band.height))
                guard !piece.isEmpty else { continue }
                fills.append(piece)
            }
        }
        return fills
    }

    /// Whether the break that closes this line is itself inside the selection.
    /// A soft-wrapped line has no break to select, and the last line of a
    /// selection ends where its text does — the stub is what separates
    /// "selected up to here" from "selected through the end of the line".
    private func isBreakSelected(_ line: NSRange, in text: NSString, selection: NSRange) -> Bool {
        let last = NSMaxRange(line) - 1
        guard line.length > 0, last < text.length,
              last >= selection.location, last < NSMaxRange(selection) else { return false }
        switch text.character(at: last) {
        case 0x000A, 0x000D, 0x2028, 0x2029: return true
        default: return false
        }
    }

    /// Which side of the line its text sits on, and so which side the stub for
    /// a selected line break belongs on.
    private func isRightToLeft(characterAt index: Int) -> Bool {
        guard let storage = textStorage, index >= 0, index < storage.length else { return false }
        let style = storage.attribute(.paragraphStyle, at: index,
                                      effectiveRange: nil) as? NSParagraphStyle
        return style?.baseWritingDirection == .rightToLeft
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard showsInvisibleMarks, let storage = textStorage else { return }

        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let marks = Self.invisibleMarks(in: storage.string as NSString, range: charRange)
        guard !marks.isEmpty else { return }

        NSGraphicsContext.saveGraphicsState()
        for mark in marks {
            let glyphIndex = glyphIndexForCharacter(at: mark.index)
            guard glyphIndex < numberOfGlyphs else { continue }

            var fragment = lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            let position = location(forGlyphAt: glyphIndex)
            fragment.origin.x += origin.x
            fragment.origin.y += origin.y

            let width: CGFloat = mark.isDirectional ? 2.0 : 1.0
            let rect = NSRect(x: fragment.origin.x + position.x - width / 2,
                              y: fragment.origin.y + 1,
                              width: width,
                              height: max(fragment.height - 2, 4))
            (mark.isDirectional ? markerColor : subtleMarkerColor).setFill()
            NSBezierPath(roundedRect: rect, xRadius: width / 2, yRadius: width / 2).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
