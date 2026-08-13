import AppKit

private func makeTextView(_ source: String, language: Language = Languages.named("swift")!)
    -> EditorTextView {
    let storage = NSTextStorage(string: source)
    let layoutManager = EditorLayoutManager()
    let container = NSTextContainer(size: NSSize(width: 900, height: 10_000_000))
    layoutManager.addTextContainer(container)
    storage.addLayoutManager(layoutManager)

    let textView = EditorTextView(frame: NSRect(x: 0, y: 0, width: 900, height: 600),
                                  textContainer: container)
    textView.configureForCode()
    textView.indentUnit = "    "
    textView.lineCommentPrefix = language.commentPrefix
    return textView
}

private func type(_ textView: EditorTextView, _ characters: String) {
    for character in characters {
        textView.insertText(String(character), replacementRange: textView.selectedRange())
    }
}

func editorTextViewTests() {
    suite("Editing behaviour") {

        test("brackets and quotes auto-close") {
            let view = makeTextView("")
            type(view, "(")
            expectEqual(view.string, "()")
            expectEqual(view.selectedRange().location, 1, "caret sits between the pair")

            let quotes = makeTextView("")
            type(quotes, "\"")
            expectEqual(quotes.string, "\"\"")
        }

        test("typing a closer skips over the auto-inserted one") {
            let view = makeTextView("")
            type(view, "(")
            type(view, ")")
            expectEqual(view.string, "()", "should not produce ())")
            expectEqual(view.selectedRange().location, 2)
        }

        test("a quote against a word does not auto-close") {
            // `don't` must not sprout a second apostrophe.
            let view = makeTextView("don")
            view.setSelectedRange(NSRange(location: 3, length: 0))
            type(view, "'")
            expectEqual(view.string, "don'")
        }

        test("typing over a selection wraps it in the pair") {
            let view = makeTextView("value")
            view.setSelectedRange(NSRange(location: 0, length: 5))
            type(view, "(")
            expectEqual(view.string, "(value)")
            expectEqual(view.selectedRange(), NSRange(location: 1, length: 5))
        }

        test("newline preserves indentation") {
            let view = makeTextView("    let x = 1")
            view.setSelectedRange(NSRange(location: 13, length: 0))
            view.insertNewline(nil)
            expectEqual(view.string, "    let x = 1\n    ")
        }

        test("newline after an opening brace indents one level further") {
            let view = makeTextView("    func f() {")
            view.setSelectedRange(NSRange(location: 14, length: 0))
            view.insertNewline(nil)
            expectEqual(view.string, "    func f() {\n        ")
        }

        test("newline between a brace pair opens a block") {
            let view = makeTextView("if x {}")
            view.setSelectedRange(NSRange(location: 6, length: 0))
            view.insertNewline(nil)
            expectEqual(view.string, "if x {\n    \n}")
            expectEqual(view.selectedRange().location, 11, "caret lands on the blank middle line")
        }

        test("comment toggle adds and removes a prefix") {
            let view = makeTextView("let a = 1\nlet b = 2\n")
            view.setSelectedRange(NSRange(location: 0, length: 19))
            view.toggleComment(nil)
            expectEqual(view.string, "// let a = 1\n// let b = 2\n")

            view.setSelectedRange(NSRange(location: 0, length: 25))
            view.toggleComment(nil)
            expectEqual(view.string, "let a = 1\nlet b = 2\n")
        }

        test("comment toggle uses the language's prefix") {
            let view = makeTextView("x = 1\n", language: Languages.named("python")!)
            view.setSelectedRange(NSRange(location: 0, length: 5))
            view.toggleComment(nil)
            expectEqual(view.string, "# x = 1\n")
        }

        test("comment toggle aligns to the shallowest indent") {
            let view = makeTextView("    a\n        b\n")
            view.setSelectedRange(NSRange(location: 0, length: 15))
            view.toggleComment(nil)
            expectEqual(view.string, "    // a\n    //     b\n")
        }

        test("shift right and shift left") {
            let view = makeTextView("a\nb\n")
            view.setSelectedRange(NSRange(location: 0, length: 3))
            view.indentSelection(nil)
            expectEqual(view.string, "    a\n    b\n")

            view.setSelectedRange(NSRange(location: 0, length: 11))
            view.outdentSelection(nil)
            expectEqual(view.string, "a\nb\n")
        }

        test("duplicate and delete line") {
            let view = makeTextView("one\ntwo\n")
            view.setSelectedRange(NSRange(location: 0, length: 0))
            view.duplicateLine(nil)
            expectEqual(view.string, "one\none\ntwo\n")

            view.setSelectedRange(NSRange(location: 0, length: 0))
            view.deleteLine(nil)
            expectEqual(view.string, "one\ntwo\n")
        }

        test("move line up and down") {
            let view = makeTextView("one\ntwo\nthree\n")
            view.setSelectedRange(NSRange(location: 4, length: 0))   // on "two"
            view.moveLineUp(nil)
            expectEqual(view.string, "two\none\nthree\n")

            view.moveLineDown(nil)
            expectEqual(view.string, "one\ntwo\nthree\n")
        }

        test("moving beyond the ends is a no-op") {
            let view = makeTextView("only\n")
            view.setSelectedRange(NSRange(location: 0, length: 0))
            view.moveLineUp(nil)
            expectEqual(view.string, "only\n")
        }

        test("pasted CRLF is normalized to LF") {
            let view = makeTextView("")
            view.insertText("a\r\nb\rc", replacementRange: view.selectedRange())
            expectEqual(view.string, "a\nb\nc")
        }

        test("bidi control insertion places the requested scalar") {
            let view = makeTextView("ab")
            view.setSelectedRange(NSRange(location: 1, length: 0))
            let item = NSMenuItem(title: "RLM", action: nil, keyEquivalent: "")
            item.tag = 0x200F
            view.insertBidiControl(item)
            expectEqual(view.string, "a\u{200F}b")
        }

        test("comment toggle is unavailable without a comment syntax") {
            let view = makeTextView("text", language: Languages.plain)
            let item = NSMenuItem(title: "Toggle Comment",
                                  action: #selector(EditorTextView.toggleComment(_:)),
                                  keyEquivalent: "")
            expectFalse(view.validateMenuItem(item))
        }
    }
}
