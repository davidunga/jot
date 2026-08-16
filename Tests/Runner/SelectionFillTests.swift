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

func selectionFillTests() {
    suite("Selection fill") {

        test("a fill stops where the line's text stops") {
            // "abc" and a break, a bare break, then "de" with no break at all.
            let widths = selection("abc\n\nde", NSRange(location: 0, length: 7))
            expectEqual(widths.count, 3, "one fill per line")
            expectEqual(widths.first, 4, "three characters and a stub for the break")
            // Without the stub a blank line inside a selection would vanish.
            expectEqual(widths.dropFirst().first, 1, "a blank line is the stub alone")
            // The bug this guards: every line used to get the stub, so the last
            // one ran a character past its final letter.
            expectEqual(widths.last, 2, "no break selected, so no stub")
        }

        test("the last line of a document is not padded either") {
            let widths = selection("ab", NSRange(location: 0, length: 2))
            expectEqual(widths, [2])
        }

        test("a selection that stops short of the break stops short of the stub") {
            // Selecting "abc" out of "abc\n" leaves the break unselected.
            expectEqual(selection("abc\nde", NSRange(location: 0, length: 3)), [3])
            expectEqual(selection("abc\nde", NSRange(location: 0, length: 4)), [4])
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
