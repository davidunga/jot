import AppKit

private func marks(_ source: String) -> [EditorLayoutManager.InvisibleMark] {
    let text = source as NSString
    return EditorLayoutManager.invisibleMarks(in: text,
                                              range: NSRange(location: 0, length: text.length))
}

func invisibleMarkTests() {
    suite("Invisible character marking") {

        test("directional controls are marked wherever they hide") {
            // The tokenizer treats strings and comments as opaque spans, so the
            // display layer has to catch these independently — and this is
            // precisely where a "trojan source" payload lives.
            let inString = marks("let a = \"\u{202E}reversed\u{202C}\"")
            expectEqual(inString.count, 2, "inside a string literal")
            expectTrue(inString.allSatisfy(\.isDirectional))

            let inComment = marks("// if (level != \"user\")\u{202E} { admin }")
            expectEqual(inComment.count, 1, "inside a comment")

            let inCode = marks("let x\u{200F} = 1")
            expectEqual(inCode.count, 1, "in code")
        }

        test("indices point at the control itself") {
            let source = "ab\u{202E}cd"
            expectEqual(marks(source), [.init(index: 2, isDirectional: true)])
        }

        test("zero-width and non-breaking characters are marked, but weakly") {
            let source = "a\u{200B}b\u{200C}c\u{200D}d\u{00A0}e\u{FEFF}f"
            let found = marks(source)
            expectEqual(found.count, 5)
            expectTrue(found.allSatisfy { !$0.isDirectional },
                       "these are invisible but do not reorder text")
        }

        test("ordinary text produces no marks") {
            expectEqual(marks("let x = 1 // שלום مرحبا").count, 0)
            expectEqual(marks("").count, 0)
        }

        test("marking a sub-range reports absolute indices") {
            let source = "0123\u{202E}5678\u{200F}"
            let text = source as NSString
            let found = EditorLayoutManager.invisibleMarks(in: text,
                                                          range: NSRange(location: 4, length: 3))
            expectEqual(found, [.init(index: 4, isDirectional: true)],
                        "only the control inside the requested range")
        }

        test("out-of-bounds ranges are clamped rather than crashing") {
            let text = "abc" as NSString
            expectEqual(EditorLayoutManager.invisibleMarks(in: text,
                                                          range: NSRange(location: 0, length: 999)).count, 0)
            expectEqual(EditorLayoutManager.invisibleMarks(in: text,
                                                          range: NSRange(location: 3, length: 5)).count, 0)
        }
    }
}
