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
    // Fixed rather than derived from the preferences, so the editing tests
    // read the same however the tab settings are configured.
    textView.indentUnit = "    "
    textView.lineCommentPrefix = language.commentPrefix
    textView.colonOpensBlock = language.colonOpensBlock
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

        test("newline after a colon indents only where a colon opens a block") {
            let python = makeTextView("def f():", language: Languages.named("python")!)
            python.setSelectedRange(NSRange(location: 8, length: 0))
            python.insertNewline(nil)
            expectEqual(python.string, "def f():\n    ")

            // A trailing colon in a brace language is a `case` label, a type
            // annotation or a key — none of which open anything.
            for language in [Languages.named("swift")!, Languages.named("css")!, Languages.plain] {
                let view = makeTextView("    case .a:", language: language)
                view.setSelectedRange(NSRange(location: 12, length: 0))
                view.insertNewline(nil)
                expectEqual(view.string, "    case .a:\n    ", language.name)
            }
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

        test("indentation is a tab, except where the language forbids one") {
            let pane = EditorPane(theme: .dark)
            expectEqual(pane.textView.indentUnit, "\t", "a tab out of the box")

            pane.language = Languages.named("yaml")!
            expectEqual(pane.textView.indentUnit, "  ", "a tab in YAML indentation is a parse error")

            pane.language = Languages.named("python")!
            expectEqual(pane.textView.indentUnit, "\t")

            // …and the auto-indent on Return goes through the same unit.
            pane.setContents("def f():")
            pane.textView.setSelectedRange(NSRange(location: 8, length: 0))
            pane.textView.insertNewline(nil)
            expectEqual(pane.storage.string, "def f():\n\t")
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

        test("the context menu drops the stock text-processing submenus") {
            let view = makeTextView("hello world")
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                                  styleMask: [.titled], backing: .buffered, defer: true)
            window.contentView?.addSubview(view)
            view.setSelectedRange(NSRange(location: 0, length: 5))

            let click = NSEvent.mouseEvent(with: .rightMouseDown,
                                           location: NSPoint(x: 100, y: 100),
                                           modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: 1, pressure: 1)
            guard let click, let menu = view.menu(for: click) else {
                check(false, "no context menu to inspect")
                return
            }

            func actions(in menu: NSMenu) -> [Selector] {
                menu.items.flatMap { item -> [Selector] in
                    (item.action.map { [$0] } ?? []) + (item.submenu.map(actions) ?? [])
                }
            }
            let present = Set(actions(in: menu))
            for gone in [#selector(NSText.showGuessPanel(_:)),
                         #selector(NSTextView.toggleSmartInsertDelete(_:)),
                         #selector(NSTextView.startSpeaking(_:)),
                         #selector(NSTextView.changeLayoutOrientation(_:))] {
                expectFalse(present.contains(gone), "\(gone) should be gone from the context menu")
            }
            // Editing commands are untouched.
            expectTrue(present.contains(#selector(NSText.copy(_:))), "Copy survives")

            expectFalse(menu.items.last?.isSeparatorItem ?? false, "no separator left dangling")
            let adjacent = zip(menu.items, menu.items.dropFirst())
                .contains { $0.isSeparatorItem && $1.isSeparatorItem }
            expectFalse(adjacent, "no doubled separators")
        }

        // AppKit only offers AutoFill on a focused window, so it never reaches
        // the menu a headless test can build. The filter is exercised directly
        // instead, on a stand-in shaped the way AppKit builds the real one: a
        // submenu whose contents arrive only once it is opened.
        test("the context menu drops AutoFill") {
            let menu = NSMenu()
            menu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: ""))
            menu.addItem(.separator())
            for title in ["AutoFill", "Auto Fill"] {
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = NSMenu(title: title)
                menu.addItem(item)
            }

            EditorTextView.prune(menu)

            expectEqual(menu.items.map(\.title), ["Copy"])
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
