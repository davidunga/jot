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
