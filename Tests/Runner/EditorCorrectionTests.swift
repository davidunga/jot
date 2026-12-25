import AppKit

private func pane(_ text: String = "") -> EditorPane {
    let pane = EditorPane(theme: .light)
    pane.draftStore = DraftStore(directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("jot-editor-\(UUID().uuidString)"))
    pane.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
    pane.layoutSubtreeIfNeeded()
    pane.setContents(text)
    return pane
}

private func type(_ pane: EditorPane, _ text: String) {
    for character in text {
        pane.textView.insertText(String(character), replacementRange: pane.textView.selectedRange())
    }
}

private func caret(_ pane: EditorPane, _ location: Int, _ length: Int = 0) {
    pane.textView.setSelectedRange(NSRange(location: location, length: length))
}

/// The direction each paragraph is laid out in.
private func directions(_ pane: EditorPane) -> [NSWritingDirection] {
    let text = pane.storage.string as NSString
    var result: [NSWritingDirection] = []
    var location = 0
    while location < text.length {
        let style = pane.storage.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle
        result.append(style?.baseWritingDirection ?? .natural)
        location = NSMaxRange(text.paragraphRange(for: NSRange(location: location, length: 0)))
    }
    return result
}

private func firstStrong(_ text: String) -> TextDirection {
    BiDi.firstStrongDirection(in: text as NSString, range: NSRange(location: 0, length: text.utf16.count))
}

private func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
    func luminance(_ color: NSColor) -> CGFloat {
        let c = color.usingColorSpace(.sRGB)!
        func linear(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }
    let (x, y) = (luminance(a), luminance(b))
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
}

func editorCorrectionTests() {
    suite("Edt 1.11 follow-up — direction parity") {
        test("initial styling and a fresh Auto pass agree across a chunk boundary") {
            // The 16,384th UTF-16 unit is the high surrogate of the emoji.
            let text = "א\n" + String(repeating: "x", count: 16_381)
                + "🎉\n123\n\u{2067}abc\u{2069} שלום\nabc\n\n"
            let sample = pane(text)
            defer { sample.retire() }
            let expected: [NSWritingDirection] = [
                .rightToLeft, .leftToRight, .rightToLeft, .rightToLeft, .leftToRight, .rightToLeft
            ]
            expectEqual(directions(sample), expected)
            sample.directionMode = .forceLTR
            sample.directionMode = .auto
            expectEqual(directions(sample), expected)
            expectEqual(Data(sample.storage.string.utf8), Data(text.utf8))
        }

        test("styling in pieces agrees with the full pass on its own") {
            let long = String(repeating: "x", count: 20_000)
            for text in ["שלום\n12\n\nabc\n", "abc\n12\n\nשלום\n", "1 \(long) שלום\n34\n\(long)\n",
                         "\u{2067}abc\u{2069} 1\nשלום \u{2066}א\u{2069}\n\u{2067}\n\n\n"] {
                let sample = pane(text)
                let styled = sample.styled(text)
                expectTrue(styled.string.utf8.elementsEqual(text.utf8))
                for (index, unit) in text.utf16.enumerated() where unit == 0x0A {
                    func direction(_ from: NSAttributedString) -> Int? {
                        (from.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)?
                            .baseWritingDirection.rawValue
                    }
                    expectEqual(direction(styled), direction(sample.storage), "\(index)")
                }
            }
        }
    }

    suite("Unicode bidi classes") {

        test("punctuation, digits and marks in an RTL block are not letters") {
            expectEqual(firstStrong("\u{060C} English"), .ltr, "Arabic comma")
            expectEqual(firstStrong("\u{060C} مرحبا"), .rtl)
            expectEqual(firstStrong("\u{064B}\u{05B0} abc"), .ltr, "combining marks")
            expectEqual(firstStrong("\u{066A}\u{0600}\u{06DD}١٢٣ abc"), .ltr, "signs and digits")
            expectEqual(firstStrong("\u{061B}"), .rtl, "the Arabic semicolon is class AL")
            expectEqual(firstStrong("\u{07C1}"), .rtl, "NKo digits are class R")
        }

        test("letters beyond the usual blocks count") {
            expectEqual(firstStrong("ªµº"), .ltr)
            expectEqual(firstStrong("\u{1D400}"), .ltr, "mathematical bold A")
            expectEqual(firstStrong("ａ"), .ltr, "fullwidth")
            expectEqual(firstStrong("×÷ שלום"), .rtl, "signs among the Latin letters are neutral")
        }

        test("an isolate runs to its PDI or the end of the paragraph") {
            expectEqual(firstStrong("\u{2067}שלום\u{2069} English"), .ltr)
            expectEqual(firstStrong("\u{2067}\u{2066}a\u{2069}ש\u{2069} b"), .ltr, "nested")
            expectEqual(firstStrong("\u{2066}abc שלום"), .neutral, "never closed")
            expectEqual(firstStrong("\u{2066}abc\nשלום"), .rtl, "the next paragraph starts afresh")
        }

        test("RTL scripts outside the BMP are found, wherever they fall") {
            for padding in 510...513 {
                expectEqual(firstStrong(String(repeating: " ", count: padding) + "\u{1E900}"), .rtl)
            }
            let adlam = "abc \u{1E900}" as NSString
            expectTrue(BiDi.containsRTL(in: adlam, range: NSRange(location: 0, length: adlam.length)))
            let emoji = "abc \u{1F600}" as NSString
            expectFalse(BiDi.containsRTL(in: emoji, range: NSRange(location: 0, length: emoji.length)))
        }

        test("paragraphs lay out by their own first strong character") {
            let sample = pane("\u{060C} English after an Arabic comma\n123 שלום — 01\n١٢٣ مرحبا\n"
                              + "let number = 42 // בדיקה\n\u{2067}שלום\u{2069} English after isolate\n")
            expectEqual(directions(sample), [.leftToRight, .rightToLeft, .rightToLeft, .leftToRight, .leftToRight])
        }
    }

    suite("Paragraph direction") {

        test("a paragraph set by hand keeps its direction and leaves others alone") {
            let sample = pane("one\ntwo\nthree\n")
            caret(sample, 5)
            sample.textView.makeBaseWritingDirectionRightToLeft(nil)
            expectEqual(directions(sample), [.leftToRight, .rightToLeft, .leftToRight])
            expectEqual(sample.paragraphDirection, .rtl)
            expectFalse(sample.textView.undoManager?.canUndo ?? true)

            caret(sample, 4)
            type(sample, "x")
            sample.resolveDirection(rescanDocument: true)
            expectEqual(directions(sample), [.leftToRight, .rightToLeft, .leftToRight], "through an edit")

            sample.textView.makeBaseWritingDirectionLeftToRight(nil)
            expectEqual(directions(sample)[1], .leftToRight)
            sample.setContents("שלום\nabc")
            expectEqual(directions(sample), [.rightToLeft, .leftToRight], "gone with the text it was on")
        }

        test("paragraphs without letters follow when the document turns") {
            let sample = pane("12.\nabc\n\n34!\nשלום\nenglish\n56\n")
            let auto: [NSWritingDirection] = [.leftToRight, .leftToRight, .leftToRight, .leftToRight,
                                              .rightToLeft, .leftToRight, .leftToRight]
            let turned: [NSWritingDirection] = [.rightToLeft, .rightToLeft, .rightToLeft, .rightToLeft,
                                                .rightToLeft, .leftToRight, .leftToRight]
            caret(sample, (sample.storage.string as NSString).range(of: "56").location)
            sample.setParagraphDirection(.ltr)
            expectEqual(directions(sample), auto)

            caret(sample, 4, 3)
            sample.textView.insertText("אבג", replacementRange: sample.textView.selectedRange())
            expectEqual(directions(sample), turned, "all but the one set by hand")
            expectTrue(sample.gutter.isTrailing)
            expectEqual(sample.textView.selectedRange(), NSRange(location: 7, length: 0))
            expectEqual(sample.storage.string, "12.\nאבג\n\n34!\nשלום\nenglish\n56\n")

            sample.textView.undoManager?.undo()
            expectEqual(directions(sample), auto)
            expectFalse(sample.gutter.isTrailing)
            sample.textView.undoManager?.redo()
            expectEqual(directions(sample), turned)
            sample.directionMode = .forceLTR
            expectTrue(directions(sample).allSatisfy { $0 == .leftToRight })
        }

        test("an empty last line takes the document's new direction") {
            let sample = pane("abc\n")
            caret(sample, 0, 3)
            sample.textView.insertText("אבג\n", replacementRange: sample.textView.selectedRange())
            caret(sample, sample.storage.length)
            type(sample, "1")
            expectEqual(directions(sample).last, .rightToLeft)
        }

        test("a direction set by hand does not travel with the caret") {
            let sample = pane("12\n34\n")
            caret(sample, 0)
            sample.setParagraphDirection(.rtl)
            caret(sample, 4)
            type(sample, "5")
            expectEqual(directions(sample), [.rightToLeft, .leftToRight])
            expectTrue(sample.paragraphDirection == nil)
        }

        test("an empty document is typed in its own direction") {
            for (mode, expected) in [(DirectionMode.forceRTL, NSWritingDirection.rightToLeft), (.forceLTR, .leftToRight)] {
                let sample = pane()
                sample.directionMode = mode
                type(sample, "12\n3")
                expectEqual(directions(sample), [expected, expected])
            }
        }

        test("fonts settled in pieces are the ones AppKit would choose") {
            let text = "abc שלום 1\nمرحبا 日本 🎉\n\n(שלום)\n"
            let sample = pane(text)
            let plain = NSTextStorage(string: text, attributes: [.font: EditorFont.monospaced(size: Settings.shared.fontSize)])
            for index in 0..<text.utf16.count {
                expectEqual(sample.storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont,
                            plain.attribute(.font, at: index, effectiveRange: nil) as? NSFont, "\(index)")
            }
        }

        test("natural returns a paragraph to following its text") {
            let sample = pane("שלום\nabc")
            caret(sample, 0)
            sample.textView.makeBaseWritingDirectionLeftToRight(nil)
            expectEqual(directions(sample), [.leftToRight, .leftToRight])
            sample.textView.makeBaseWritingDirectionNatural(nil)
            expectEqual(directions(sample), [.rightToLeft, .leftToRight])
        }

        test("an empty line can be given a direction before it is typed on") {
            let sample = pane("abc\n")
            caret(sample, 4)
            sample.textView.makeBaseWritingDirectionRightToLeft(nil)
            type(sample, "def")
            expectEqual(directions(sample), [.leftToRight, .rightToLeft])
        }

        test("the arrows are the system's for paragraphs, with Shift for the document") {
            _ = NSApplication.shared
            let items = MenuBuilder.build().items.compactMap(\.submenu).first { $0.title == "Text" }?.items ?? []
            let left = String(UnicodeScalar(UInt32(NSLeftArrowFunctionKey))!)
            func key(_ title: String) -> (String, NSEvent.ModifierFlags)? {
                items.first { $0.title == title }.map { ($0.keyEquivalent, $0.keyEquivalentModifierMask) }
            }
            expectTrue(key("Paragraph: Right-to-Left") ?? ("", []) == (left, [.command, .control]))
            expectTrue(key("Document: Right-to-Left") ?? ("", []) == (left, [.command, .control, .shift]))
            let sample = pane("abc")
            let item = items.first { $0.title == "Paragraph: Right-to-Left" }!
            expectTrue(sample.textView.validateMenuItem(item))
            sample.directionMode = .forceLTR
            expectFalse(sample.textView.validateMenuItem(item))
        }

        test("size does not change how paragraphs resolve") {
            // There used to be a limit at two million units.
            let sample = pane(String(repeating: "let a = 1\nשלום עולם\n", count: 105_300))
            expectTrue(sample.storage.length > 2_100_000)
            let found = directions(sample)
            expectEqual(Array(found.prefix(2) + found.suffix(2)),
                        [.leftToRight, .rightToLeft, .leftToRight, .rightToLeft])
        }
    }

    suite("Editing corrections") {

        test("pasted text goes in literally") {
            for bracket in ["(", "\"", ")"] {
                let empty = pane()
                empty.textView.insertLiterally(bracket)
                expectEqual(empty.textView.string, bracket)

                let selected = pane("value")
                caret(selected, 0, 5)
                selected.textView.insertLiterally(bracket)
                expectEqual(selected.textView.string, bracket, "replaces, not wraps")
            }
            let closer = pane("()")
            caret(closer, 1)
            closer.textView.insertLiterally(")")
            expectEqual(closer.textView.string, "())")
            let lines = pane()
            lines.textView.insertLiterally("a\r\nb\rc")
            expectEqual(lines.textView.string, "a\nb\nc")
        }

        test("the editor leaves the cursor alone under an open menu") {
            let sample = pane("text")
            let event = NSEvent.enterExitEvent(with: .cursorUpdate, location: .zero, modifierFlags: [],
                                               timestamp: 0, windowNumber: 0, context: nil,
                                               eventNumber: 0, trackingNumber: 0, userData: nil)!
            let menu = NSMenu()
            NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
            expectTrue(MenuTracking.isActive)
            NSCursor.iBeam.set()
            sample.textView.cursorUpdate(with: event)
            expectTrue(NSCursor.current == .arrow)
            NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
            expectFalse(MenuTracking.isActive)
        }

        test("a paste is one undo step") {
            let sample = pane()
            type(sample, "ab")
            sample.textView.insertLiterally("(")
            type(sample, "cd")
            expectEqual(sample.textView.string, "ab(cd")
            sample.textView.breakUndoCoalescing()
            // Headless, no event loop closes a group between the steps, so what
            // can be checked is that undoing returns to the start and redoing
            // brings back the literal text.
            while sample.textView.undoManager?.canUndo ?? false { sample.textView.undoManager?.undo() }
            expectEqual(sample.textView.string, "")
            while sample.textView.undoManager?.canRedo ?? false { sample.textView.undoManager?.redo() }
            expectEqual(sample.textView.string, "ab(cd")
        }

        test("each tab has its own undo history") {
            let workspace = WorkspaceViewController()
            let window = NSWindow(contentViewController: workspace)
            window.isReleasedWhenClosed = false
            let a = workspace.newTab(nil)
            type(a, "first")
            a.textView.breakUndoCoalescing()

            let file = FileManager.default.temporaryDirectory.appendingPathComponent("jot-undo-\(UUID()).txt")
            try? "second".write(to: file, atomically: true, encoding: .utf8)
            workspace.open(url: file)
            let b = workspace.currentPane!
            expectFalse(b === a)
            expectFalse(b.textView.undoManager?.canUndo ?? true)
            expectTrue(a.textView.undoManager?.canUndo ?? false, "opening a file leaves it alone")

            // Through the responder chain, as Edit ▸ Undo goes.
            window.makeFirstResponder(b.textView)
            window.firstResponder?.tryToPerform(Selector(("undo:")), with: nil)
            expectEqual(a.textView.string, "first", "undoing in one tab does not reach into another")

            workspace.select(index: 0)
            window.makeFirstResponder(a.textView)
            workspace.closeTab(at: 1)
            window.firstResponder?.tryToPerform(Selector(("undo:")), with: nil)
            expectEqual(a.textView.string, "")
            a.retire()
        }

        test("the caret names an invisible character it touches") {
            let sample = pane("a\u{202E}b \"\u{200F}\"")
            expectTrue(sample.invisibleAtCaret == nil)
            caret(sample, 1)
            expectEqual(sample.invisibleAtCaret, "RLO — right-to-left override")
            caret(sample, 2)
            expectEqual(sample.invisibleAtCaret, "RLO — right-to-left override")
            caret(sample, 5, 1)
            expectEqual(sample.invisibleAtCaret, "RLM — right-to-left mark", "inside a string, selected")
            caret(sample, 0, 4)
            expectTrue(sample.invisibleAtCaret == nil)
            expectFalse(sample.textView.undoManager?.canUndo ?? true)
        }

        test("a line too long to paint still hands its state to the next") {
            let sample = pane("let a = 1\n/*" + String(repeating: "x", count: Highlighter.paintedLineLimit)
                              + "\nlet b = 2 */\nlet c = 3\n")
            sample.language = Languages.named("swift")!
            func color(at text: String) -> NSColor? {
                let index = (sample.storage.string as NSString).range(of: text).location
                return sample.layoutManager.temporaryAttributes(atCharacterIndex: index, effectiveRange: nil)[.foregroundColor] as? NSColor
            }
            sample.highlighter.highlight(charRange: NSRange(location: 0, length: sample.storage.length))
            expectTrue(color(at: "xxx") == nil, "left plain")
            expectEqual(color(at: "let b"), color(at: "= 2"), "inside the comment")
            expectEqual(color(at: "let c"), color(at: "let a"), "and out of it")
            expectFalse(color(at: "let b") == color(at: "let c"))
        }

        test("an untitled document is just that, whatever is in it") {
            let sample = pane("\n  shopping list \nmilk")
            expectEqual(sample.title, "Untitled")
            expectEqual(sample.toolTipText, "shopping list", "the tooltip tells them apart")
        }
    }

    suite("Tab overflow") {

        func bar(_ count: Int, width: CGFloat) -> TabBarView {
            let bar = TabBarView(frame: NSRect(x: 0, y: 0, width: width, height: TabBarView.preferredHeight))
            bar.items = (0..<count).map {
                TabItem(title: "tab \($0)", isDirty: false, tooltip: "", url: nil)
            }
            return bar
        }
        func visibleTabs(_ bar: TabBarView) -> Set<Int> {
            Set(stride(from: CGFloat(0), to: bar.bounds.width, by: 2)
                .compactMap { bar.tabIndex(at: NSPoint(x: $0, y: 10)) })
        }

        test("twelve tabs in the narrowest window all stay reachable") {
            let bar = bar(12, width: 480)
            expectFalse(bar.overflowFrame.isEmpty)
            for index in [11, 0, 6, 5, 7] {
                bar.selectedIndex = index
                expectTrue(visibleTabs(bar).contains(index), "tab \(index) is in view")
                expectTrue(bar.bounds.contains(bar.plusFrame) && !bar.strip.intersects(bar.plusFrame))
            }
            expectEqual(bar.overflowMenu().items.count, 12)
            expectEqual(bar.overflowMenu().items.first { $0.state == .on }?.tag, 7)
        }

        test("resizing keeps the selected tab in view, and the list button in place") {
            let bar = bar(12, width: 1_600)
            expectFalse(bar.overflowFrame.isEmpty, "the list is always there")
            bar.selectedIndex = 11
            bar.setFrameSize(NSSize(width: 480, height: TabBarView.preferredHeight))
            expectTrue(visibleTabs(bar).contains(11))
            bar.setFrameSize(NSSize(width: 1_600, height: TabBarView.preferredHeight))
            expectEqual(visibleTabs(bar).count, 12)
        }

        test("rows in the tab list go to a tab or close it") {
            let workspace = WorkspaceViewController()
            for words in ["a", "b", "c"] { type(workspace.newTab(nil), words) }
            workspace.panes.forEach { $0.draftStore = DraftStore(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("jot-rows-\(UUID().uuidString)")) }
            workspace.panes.forEach { $0.draftStore.moveToTrash = { try FileManager.default.removeItem(at: $0) } }
            let bar = workspace.view.subviews.compactMap { $0 as? TabBarView }.first!
            // One menu throughout: it stays open and follows along.
            let menu = bar.overflowMenu()
            func click(_ index: Int, close: Bool) {
                let row = menu.items[index].view as! TabMenuRow
                row.click(at: close ? NSPoint(x: row.closeRect.midX, y: row.closeRect.midY) : NSPoint(x: 60, y: 12))
                // The action runs on a later turn.
                var isDone = false
                DispatchQueue.main.async { isDone = true }
                let deadline = Date().addingTimeInterval(3)
                while !isDone, Date() < deadline {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.01))
                }
            }
            click(0, close: false)
            expectEqual(workspace.selectedIndex, 0)
            expectEqual(menu.items.map(\.state), [.on, .off, .off], "the tick moves")
            expectEqual(workspace.panes.count, 3)
            click(1, close: true)
            expectEqual(workspace.panes.map(\.textView.string), ["a", "c"])
            expectEqual(menu.items.count, 2)
            click(1, close: true)
            expectEqual(workspace.panes.map(\.textView.string), ["a"], "the rows act on where they are now")

            workspace.panes[0].draftStore.moveToTrash = { _ in throw CocoaError(.fileWriteNoPermission) }
            var asked = 0
            workspace.dialogs.ask = { _, _ in asked += 1; return .cancel }
            expectFalse(workspace.closeTabQuietly(at: 0), "this one needs asking about")
            expectEqual([asked, workspace.panes.count], [0, 1])
            workspace.panes.forEach { $0.retire() }
        }

        test("VoiceOver gets every tab and both buttons") {
            let children = bar(12, width: 480).accessibilityChildren() as? [NSAccessibilityElement] ?? []
            expectEqual(children.count, 14)
            expectEqual(children.first?.accessibilityLabel(), "tab 0")
            expectEqual(children.suffix(2).map { $0.accessibilityLabel() }, ["All Tabs", "New Tab"])
        }
    }

    suite("Contrast") {

        test("light text is legible, selected or not") {
            let theme = Theme.light
            let inactive = NSColor(hex: 0xDCDCDC)   // AppKit's fill in a window that is not key
            for kind in TokenKind.allCases where kind != .invisible {
                guard let color = theme.attributes(for: kind)[.foregroundColor] as? NSColor else { continue }
                expectTrue(contrast(color, theme.background) >= 4.5, "\(kind) on the background")
                expectTrue(contrast(color, theme.selection) >= 4.5, "\(kind) selected")
                expectTrue(contrast(color, inactive) >= 4, "\(kind) selected in a background window")
            }
        }

        test("dark text and both themes' labels are legible") {
            for kind in TokenKind.allCases where kind != .invisible {
                guard let color = Theme.dark.attributes(for: kind)[.foregroundColor] as? NSColor else { continue }
                expectTrue(contrast(color, Theme.dark.background) >= 4.5, "\(kind)")
            }
            for theme in [Theme.light, .dark] {
                for color in [theme.muted, theme.tabInactiveForeground, theme.tabActiveForeground] {
                    expectTrue(contrast(color, theme.chrome) >= 4.5, theme.name)
                }
            }
        }
    }
}
