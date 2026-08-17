import AppKit

/// A laid-out pane and the fills a selection would draw in it. Widths come back
/// in whole characters, which is what the rules are actually written in.
private func selection(_ source: String, _ range: NSRange,
                       given rects: ((CGFloat) -> [NSRect])? = nil) -> [CGFloat] {
    let pane = EditorPane(theme: .dark)
    pane.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
    pane.setContents(source)
    pane.layoutSubtreeIfNeeded()
    guard let container = pane.textView.textContainer else { return [] }
    pane.layoutManager.ensureLayout(for: container)

    let advance = pane.layoutManager.characterAdvance
    // What Cocoa hands over for a full-line selection: a band the width of the
    // text container, which without wrapping is ten million points across.
    let band = rects?(advance) ?? [NSRect(x: 0, y: 0, width: 10_000, height: 400)]
    let fills = pane.layoutManager.selectionFills(in: band, forCharacterRange: range) ?? []
    return fills.map { ($0.width / advance * 100).rounded() / 100 }
}

/// The stub a selected line break draws, in characters. Deliberately a sliver:
/// a break is not a character and must not be highlighted as one.
private let stub = EditorLayoutManager.breakStubShare

func selectionFillTests() {
    suite("Selection fill") {

        test("a fill stops where the line's text stops") {
            // "abc" and a break, a bare break, then "de" with no break at all.
            let widths = selection("abc\n\nde", NSRange(location: 0, length: 7))
            expectEqual(widths.count, 3, "one fill per line")
            expectEqual(widths.first, 3 + stub, "three characters and a stub for the break")
            // Without the stub a blank line inside a selection would vanish.
            expectEqual(widths.dropFirst().first, stub, "a blank line is the stub alone")
            // The bug this guards: every line used to get the stub, so the last
            // one ran past its final letter.
            expectEqual(widths.last, 2, "no break selected, so no stub")
        }

        test("the stub is a sliver, not a character") {
            // A selected break used to be filled a full character wide, which
            // read as a trailing space that was not in the file.
            check(stub < 0.5, "expected less than half a character, got \(stub)")
        }

        test("the last line of a document is not padded either") {
            let widths = selection("ab", NSRange(location: 0, length: 2))
            expectEqual(widths, [2])
        }

        test("a selection that stops short of the break stops short of the stub") {
            // Selecting "abc" out of "abc\n" leaves the break unselected.
            expectEqual(selection("abc\nde", NSRange(location: 0, length: 3)), [3])
            expectEqual(selection("abc\nde", NSRange(location: 0, length: 4)), [3 + stub])
        }

        test("a line's text sits centred in the band that highlights it") {
            // A selection fill is the line fragment, so the text has to be
            // centred in the fragment for the highlight to look centred on the
            // words. Left to itself TextKit hands every point of
            // `lineHeightMultiple`'s slack to the top of the fragment, and the
            // band then rides high over glyphs pressed against its floor.
            let pane = EditorPane(theme: .dark)
            pane.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            pane.setContents("first\nsecond\n")
            pane.layoutSubtreeIfNeeded()
            guard let container = pane.textView.textContainer,
                  let font = pane.textView.font else { return check(false, "no text view") }
            let manager = pane.layoutManager
            manager.ensureLayout(for: container)

            let ascent = manager.defaultBaselineOffset(for: font)
            let descent = manager.defaultLineHeight(for: font) - ascent
            var lines = 0
            manager.enumerateLineFragments(forGlyphRange:
                NSRange(location: 0, length: manager.numberOfGlyphs)) { fragment, _, _, glyphs, _ in
                let baseline = manager.location(forGlyphAt: glyphs.location).y
                let above = baseline - ascent
                let below = fragment.height - baseline - descent
                check(abs(above - below) < 0.01,
                      "line \(lines): \(above) above the text, \(below) below it")
                lines += 1
            }
            expectEqual(lines, 2, "both lines measured")
        }

        test("a partial selection is passed through, not widened") {
            // Cocoa's own rectangle is already right within a line; trimming
            // must only ever take away. Two characters' worth, offset into the
            // line, comes back untouched.
            let widths = selection("abcdef", NSRange(location: 1, length: 2)) { advance in
                [NSRect(x: 13 + advance, y: 0, width: advance * 2, height: 400)]
            }
            expectEqual(widths, [2])
        }
    }
}
