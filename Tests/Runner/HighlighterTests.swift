import AppKit

private func makeStack(_ source: String, _ language: Language)
    -> (storage: NSTextStorage, layoutManager: NSLayoutManager, highlighter: Highlighter) {
    let storage = NSTextStorage(string: source)
    let layoutManager = NSLayoutManager()
    let container = NSTextContainer(size: NSSize(width: 2_000, height: 10_000_000))
    layoutManager.addTextContainer(container)
    storage.addLayoutManager(layoutManager)
    let highlighter = Highlighter(textStorage: storage,
                                  layoutManager: layoutManager,
                                  language: language,
                                  theme: .dark)
    return (storage, layoutManager, highlighter)
}

private func color(_ layoutManager: NSLayoutManager, at index: Int) -> NSColor? {
    layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: index,
                                     effectiveRange: nil) as? NSColor
}

private func themeColor(_ kind: TokenKind) -> NSColor? {
    Theme.dark.attributes(for: kind)[.foregroundColor] as? NSColor
}

func highlighterTests() {
    let swift = Languages.named("swift")!

    suite("Highlighter") {

        test("applies token colours as temporary attributes") {
            let stack = makeStack("import Foundation\nlet x = 42\n", swift)
            stack.highlighter.highlight(charRange: NSRange(location: 0, length: stack.storage.length))

            expectEqual(color(stack.layoutManager, at: 0), themeColor(.keyword), "`import`")
            expectEqual(color(stack.layoutManager, at: 18), themeColor(.keyword), "`let`")
            let numberIndex = (stack.storage.string as NSString).range(of: "42").location
            expectEqual(color(stack.layoutManager, at: numberIndex), themeColor(.number))
        }

        test("leaves the text storage untouched") {
            // Colouring must not mutate storage attributes: that is what keeps
            // highlighting free of relayout.
            let stack = makeStack("let x = 1", swift)
            stack.storage.addAttribute(.foregroundColor, value: NSColor.magenta,
                                       range: NSRange(location: 0, length: stack.storage.length))
            stack.highlighter.highlight(charRange: NSRange(location: 0, length: stack.storage.length))

            let stored = stack.storage.attribute(.foregroundColor, at: 0,
                                                 effectiveRange: nil) as? NSColor
            expectEqual(stored, NSColor.magenta, "storage colour should survive highlighting")
            expectEqual(color(stack.layoutManager, at: 0), themeColor(.keyword))
        }

        test("resolves block-comment state for a viewport deep in the file") {
            // Line 1 opens a block comment; the viewport is thousands of lines
            // later, so the answer depends entirely on the state cache.
            var source = "/* opening comment\n"
            for i in 0..<5_000 { source += "filler line \(i)\n" }
            source += "*/\nlet after = 1\n"

            let stack = makeStack(source, swift)
            let index = stack.highlighter.lineIndex
            let probeLine = 4_000
            let probeRange = index.contentRange(probeLine, totalLength: stack.storage.length)

            stack.highlighter.highlight(charRange: probeRange)
            expectEqual(color(stack.layoutManager, at: probeRange.location), themeColor(.comment),
                        "line \(probeLine) is inside the block comment")

            let closingLine = index.lineNumber(at: (source as NSString).range(of: "let after").location)
            let closingRange = index.contentRange(closingLine, totalLength: stack.storage.length)
            stack.highlighter.highlight(charRange: closingRange)
            expectEqual(color(stack.layoutManager, at: closingRange.location), themeColor(.keyword),
                        "code after the comment closes should highlight normally")
        }

        test("an edit invalidates downstream scanner state") {
            let source = "let a = 1\nlet b = 2\nlet c = 3\n"
            let stack = makeStack(source, swift)
            let full = NSRange(location: 0, length: stack.storage.length)
            stack.highlighter.highlight(charRange: full)
            expectEqual(color(stack.layoutManager, at: 10), themeColor(.keyword), "`let` on line 2")

            // Open a block comment on line 1; everything after must become one.
            let insertion = "/* "
            stack.storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: insertion)
            stack.highlighter.textDidChange(editedRange: NSRange(location: 0, length: insertion.count),
                                            delta: insertion.count)
            stack.highlighter.highlight(charRange: NSRange(location: 0, length: stack.storage.length))

            let lineTwo = stack.highlighter.lineIndex.contentRange(1, totalLength: stack.storage.length)
            expectEqual(color(stack.layoutManager, at: lineTwo.location), themeColor(.comment),
                        "line 2 should now be inside the comment")
        }

        test("changing language re-colours the document") {
            let stack = makeStack("# not a comment in swift\n", swift)
            stack.highlighter.highlight(charRange: NSRange(location: 0, length: stack.storage.length))
            let asSwift = color(stack.layoutManager, at: 2)

            stack.highlighter.language = Languages.named("python")!
            stack.highlighter.highlight(charRange: NSRange(location: 0, length: stack.storage.length))
            expectEqual(color(stack.layoutManager, at: 2), themeColor(.comment),
                        "`#` starts a comment in Python")
            expectTrue(asSwift != themeColor(.comment) || asSwift == nil)
        }

        test("highlighting an empty or tiny document is safe") {
            let empty = makeStack("", swift)
            empty.highlighter.highlight(charRange: NSRange(location: 0, length: 0))

            let single = makeStack("x", swift)
            single.highlighter.highlight(charRange: NSRange(location: 0, length: 1))
            expectTrue(true, "no crash")
        }
    }
}
