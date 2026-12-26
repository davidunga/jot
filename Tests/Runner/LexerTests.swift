import Foundation

/// Tokenizes a whole document the way the highlighter does: one line at a time,
/// carrying scanner state across line boundaries.
func tokenizeAll(_ source: String, _ language: Language) -> [(text: String, kind: TokenKind)] {
    let text = source as NSString
    guard text.length > 0 else { return [] }

    let index = LineIndex()
    index.rebuild(text)

    let lexer = Lexer(language: language)
    lexer.collect = true

    var buffer = [unichar](repeating: 0, count: text.length)
    text.getCharacters(&buffer, range: NSRange(location: 0, length: text.length))

    var state = LineState.initial
    var results: [(String, TokenKind)] = []

    buffer.withUnsafeBufferPointer { raw in
        guard let base = raw.baseAddress else { return }
        for line in 0..<index.lineCount {
            let content = index.contentRange(line, totalLength: text.length)
            lexer.reset()
            lexer.scanLine(base, from: content.location, to: NSMaxRange(content),
                           base: 0, state: &state)
            for token in lexer.tokens {
                let range = NSRange(location: token.location, length: token.length)
                results.append((text.substring(with: range), token.kind))
            }
        }
    }
    return results
}

private func kindOf(_ tokens: [(text: String, kind: TokenKind)], _ needle: String) -> TokenKind? {
    tokens.first { $0.text == needle }?.kind
}

func lexerTests() {
    let swift = Languages.named("swift")!
    let python = Languages.named("python")!
    let javascript = Languages.named("javascript")!
    let markdown = Languages.named("markdown")!
    let html = Languages.named("html")!
    let json = Languages.named("json")!
    let yaml = Languages.named("yaml")!

    suite("Lexer") {

        test("swift keywords, types, numbers and comments") {
            let tokens = tokenizeAll(#"let count: Int = 0x1F  // note"#, swift)
            expectEqual(kindOf(tokens, "let"), .keyword)
            expectEqual(kindOf(tokens, "Int"), .type)
            expectEqual(kindOf(tokens, "0x1F"), .number)
            expectEqual(kindOf(tokens, "// note"), .comment)
        }

        test("escaped quotes do not terminate a string") {
            let tokens = tokenizeAll(#"let s = "a \" b" + "c""#, swift)
            let strings = tokens.filter { $0.kind == .string }.map(\.text)
            expectEqual(strings, [#""a \" b""#, #""c""#])
        }

        test("doc comments are distinct from ordinary comments") {
            let tokens = tokenizeAll("/// doc\n// plain", swift)
            expectEqual(tokens.first?.kind, .docComment)
            expectEqual(tokens.last?.kind, .comment)
        }

        test("attributes and call sites") {
            let tokens = tokenizeAll("@objc func compute(x) { helper(1) }", swift)
            expectEqual(kindOf(tokens, "@objc"), .attribute)
            expectEqual(kindOf(tokens, "compute"), .function)
            expectEqual(kindOf(tokens, "helper"), .function)
        }

        test("swift block comments nest") {
            let tokens = tokenizeAll("/* a /* b */ c */ let x", swift)
            expectEqual(kindOf(tokens, "let"), .keyword,
                        "code after a nested block comment should resume highlighting")
            expectTrue(tokens.contains { $0.kind == .comment })
        }

        test("C block comments do not nest") {
            let tokens = tokenizeAll("/* a /* b */ int x;", Languages.named("c")!)
            expectEqual(kindOf(tokens, "int"), .type)
        }

        test("block comment state carries across lines") {
            let tokens = tokenizeAll("/* start\nstill comment\nend */ let x", swift)
            expectEqual(kindOf(tokens, "let"), .keyword)
            let joined = tokens.filter { $0.kind == .comment }.map(\.text).joined()
            expectTrue(joined.contains("still comment"))
        }

        test("python triple-quoted strings span lines") {
            let tokens = tokenizeAll("x = \"\"\"one\ntwo\"\"\"\ndef f():", python)
            expectEqual(kindOf(tokens, "def"), .keyword)
            let joined = tokens.filter { $0.kind == .string }.map(\.text).joined()
            expectTrue(joined.contains("two"))
        }

        test("python hash comments") {
            let tokens = tokenizeAll("x = 1  # trailing", python)
            expectEqual(kindOf(tokens, "# trailing"), .comment)
        }

        test("javascript template literals span lines") {
            let tokens = tokenizeAll("const a = `line\nmore`;\nlet b = 1;", javascript)
            expectEqual(kindOf(tokens, "let"), .keyword)
            expectTrue(tokens.contains { $0.kind == .string && $0.text.contains("more") })
        }

        test("json keys read as properties") {
            let tokens = tokenizeAll(#"{"name": "edt", "count": 3}"#, json)
            expectEqual(kindOf(tokens, #""name""#), .property)
            expectEqual(kindOf(tokens, #""edt""#), .string)
            expectEqual(kindOf(tokens, "3"), .number)
        }

        test("yaml keys read as properties") {
            let tokens = tokenizeAll("name: edt\nreplicas: 3", yaml)
            expectEqual(kindOf(tokens, "name"), .property)
            expectEqual(kindOf(tokens, "3"), .number)
        }

        test("markdown headings and fenced code") {
            let source = "# Title\ntext `code` here\n```\nlet raw = 1\n```\nafter"
            let tokens = tokenizeAll(source, markdown)
            expectEqual(tokens.first?.kind, .heading)
            expectTrue(tokens.contains { $0.kind == .codeSpan && $0.text == "`code`" })
            expectTrue(tokens.contains { $0.kind == .codeSpan && $0.text.contains("let raw") },
                       "fence body should be code")
            expectFalse(tokens.contains { $0.kind == .codeSpan && $0.text == "after" },
                        "fence must close")
        }

        test("markdown emphasis") {
            let tokens = tokenizeAll("a **bold** and *italic* end", markdown)
            expectEqual(kindOf(tokens, "**bold**"), .strong)
            expectEqual(kindOf(tokens, "*italic*"), .emphasis)
        }

        test("markup tags and attributes") {
            let tokens = tokenizeAll(#"<a href="x">text</a>"#, html)
            expectTrue(tokens.contains { $0.kind == .keyword && $0.text == "a" })
            expectEqual(kindOf(tokens, "href"), .attribute)
            expectEqual(kindOf(tokens, #""x""#), .string)
        }

        // MARK: Injected languages

        test("a script element's body is scanned as JavaScript") {
            let source = "<p>hi</p>\n<script>\nconst x = 1;  // note\n</script>\n<p>bye</p>"
            let tokens = tokenizeAll(source, html)
            expectEqual(kindOf(tokens, "const"), .keyword)
            expectEqual(kindOf(tokens, "1"), .number)
            expectEqual(kindOf(tokens, "// note"), .comment)
            expectTrue(tokens.contains { $0.kind == .keyword && $0.text == "p" },
                       "markup should resume after the element closes")
        }

        test("a style element's body is scanned as CSS") {
            let body = ".a { color: red; --gap: 4px }  /* note */"
            let injected = tokenizeAll("<style>\n\(body)\n</style>", html)
            let native = tokenizeAll(body, Languages.named("css")!)
            // The body should come out exactly as a .css file would have it.
            expectEqual(injected.filter { $0.text != "style" && $0.kind != .punctuation }
                            .map { "\($0.text):\($0.kind)" },
                        native.filter { $0.kind != .punctuation }
                            .map { "\($0.text):\($0.kind)" })
            expectTrue(injected.contains { $0.kind == .keyword && $0.text == "style" })
        }

        test("element names are matched folding case") {
            let tokens = tokenizeAll("<SCRIPT>let x = 1;</SCRIPT>", html)
            expectEqual(kindOf(tokens, "let"), .keyword)
        }

        test("injection opens at the tag's end, not its name") {
            // The `>` can be lines below the name; the body starts only there.
            let tokens = tokenizeAll("<script\n  type=\"module\">\nlet x = 1;\n</script>", html)
            expectEqual(kindOf(tokens, "type"), .attribute,
                        "attributes still belong to the markup scanner")
            expectEqual(kindOf(tokens, "let"), .keyword)
        }

        test("a self-closing script has no body to inject") {
            let tokens = tokenizeAll("<script src=\"a.js\"/>\n<p>let</p>", html)
            expectEqual(kindOf(tokens, "let"), nil,
                        "text after a self-closing element is markup, not code")
        }

        test("injected scanner state carries across lines") {
            let source = "<script>\n/* open\nstill comment\n*/ let x = 1;\n</script>"
            let tokens = tokenizeAll(source, html)
            expectTrue(tokens.contains { $0.kind == .comment && $0.text.contains("still comment") })
            expectEqual(kindOf(tokens, "let"), .keyword,
                        "code after the block comment should resume highlighting")
        }

        test("a template literal spanning lines survives inside a script") {
            let tokens = tokenizeAll("<script>\nconst a = `one\ntwo`;\nlet b = 2;\n</script>", html)
            expectEqual(kindOf(tokens, "let"), .keyword)
            expectTrue(tokens.contains { $0.kind == .string && $0.text.contains("two") })
        }

        test("the body ends at the first closing tag, as browsers have it") {
            let tokens = tokenizeAll("<script>const s = \"</script>\";</script>", html)
            let scriptTags = tokens.filter { $0.kind == .keyword && $0.text == "script" }
            expectEqual(scriptTags.count, 3, "open, the one inside the string, and the real close")
        }

        test("an unrelated closing tag does not end a raw-text body") {
            let tokens = tokenizeAll("<script>\na = \"</style>\";\nlet b = 1;\n</script>", html)
            expectEqual(kindOf(tokens, "let"), .keyword)
        }

        test("a longer element name does not close a raw-text body") {
            // `</scripts>` and `</script-x>` are other elements, not this one.
            let tokens = tokenizeAll("<script>\na = \"</scripts>\" + \"</script-x>\";\nlet b = 1;\n</script>", html)
            expectEqual(kindOf(tokens, "let"), .keyword)
            expectEqual(tokens.filter { $0.kind == .keyword && $0.text == "script" }.count, 2,
                        "only the real open and close tags")
        }

        test("script inside a comment stays commented") {
            let tokens = tokenizeAll("<!-- <script>let x</script> -->\n<p>a</p>", html)
            expectEqual(kindOf(tokens, "let"), nil)
            expectTrue(tokens.contains { $0.kind == .comment })
        }

        test("markdown fences scan their body in the language they name") {
            let tokens = tokenizeAll("```swift\nlet x: Int = 1\n```\nafter", markdown)
            expectEqual(kindOf(tokens, "let"), .keyword)
            expectEqual(kindOf(tokens, "Int"), .type)
            expectFalse(tokens.contains { $0.kind == .codeSpan && $0.text.contains("let x") },
                        "an injected body is tokenized, not painted wholesale")
        }

        test("fence info is resolved through extensions and aliases") {
            for (info, keyword) in [("js", "const"), ("py", "def"), ("c++", "class"),
                                    ("golang", "func"), ("yml", "key")] {
                let tokens = tokenizeAll("```\(info)\n\(keyword) a\n```", markdown)
                expectTrue(tokens.contains { $0.text == keyword && $0.kind != .codeSpan },
                           "`\(info)` should resolve to a language")
            }
        }

        test("only the first word of the info string names the language") {
            let tokens = tokenizeAll("```js title=\"a.js\"\nconst x = 1\n```", markdown)
            expectEqual(kindOf(tokens, "const"), .keyword)
        }

        test("a fence naming nothing is still painted as code") {
            for info in ["", "mermaid", "{r}", "עברית"] {
                let tokens = tokenizeAll("```\(info)\nlet raw = 1\n```", markdown)
                expectTrue(tokens.contains { $0.kind == .codeSpan && $0.text.contains("let raw") },
                           "`\(info)` should fall back to a plain code span")
            }
        }

        test("an injected fence closes like any other") {
            let tokens = tokenizeAll("```swift\nlet x = 1\n```\nlet y = 2", markdown)
            expectEqual(tokens.filter { $0.kind == .keyword && $0.text == "let" }.count, 1,
                        "prose after the fence is not Swift")
        }

        test("injection is one level deep") {
            // The HTML is scanned as markup; its script body is left alone
            // rather than opening a second injection.
            let tokens = tokenizeAll("```html\n<script>let x = 1</script>\n```", markdown)
            expectTrue(tokens.contains { $0.kind == .keyword && $0.text == "script" },
                       "the markup itself is still scanned")
            expectEqual(kindOf(tokens, "let"), nil, "but it does not inject further")
        }

        test("plain text is not run through the code scanner") {
            let source = "Meeting notes (2024): item one — see helper(x), 0x1F, \"quoted\".\n// not a comment"
            let tokens = tokenizeAll(source, Languages.plain)
            expectTrue(tokens.isEmpty, "plain text produced \(tokens.count) tokens: \(tokens.map(\.text))")
        }

        test("plain text still flags invisible directional controls") {
            let tokens = tokenizeAll("an \u{202E}innocent\u{202C} line", Languages.plain)
            expectEqual(tokens.map(\.kind), [.bidiControl, .bidiControl])
        }

        test("bidi controls in code context are tokenized") {
            let tokens = tokenizeAll("let a\u{202E} = \u{200F}1", swift)
            expectEqual(tokens.filter { $0.kind == .bidiControl }.count, 2)
        }

        test("RTL text does not desynchronize the scanner") {
            let source = "let greeting = \"שלום\"  // תגובה בעברית\nlet x = 1"
            let tokens = tokenizeAll(source, swift)
            expectEqual(kindOf(tokens, "let"), .keyword)
            expectTrue(tokens.contains { $0.kind == .comment && $0.text.contains("תגובה") })
        }

        test("token ranges stay inside the document for every language") {
            let source = "let x = \"שלום\" // مرحبا\n/* a */ <tag a=\"1\"> # 0x1F\n"
            let length = (source as NSString).length
            for language in Languages.all {
                for token in tokenizeAll(source, language) {
                    _ = token
                }
                // Re-scan collecting raw ranges to assert bounds.
                let text = source as NSString
                var buffer = [unichar](repeating: 0, count: text.length)
                text.getCharacters(&buffer, range: NSRange(location: 0, length: text.length))
                let index = LineIndex()
                index.rebuild(text)
                let lexer = Lexer(language: language)
                var state = LineState.initial
                buffer.withUnsafeBufferPointer { raw in
                    guard let base = raw.baseAddress else { return }
                    for line in 0..<index.lineCount {
                        let content = index.contentRange(line, totalLength: text.length)
                        lexer.reset()
                        lexer.scanLine(base, from: content.location, to: NSMaxRange(content),
                                       base: 0, state: &state)
                        for token in lexer.tokens {
                            expectTrue(token.location >= 0 && token.location + token.length <= length,
                                       "\(language.id): token out of bounds \(token)")
                        }
                    }
                }
            }
        }

        // A scanner that fails to advance would hang the UI, not merely
        // mis-colour it, so exercise the awkward inputs.
        test("scanner always terminates on degenerate input") {
            let nasty = [
                "", " ", "\"", "'", "`", "/*", "*/", "///", "#", "@", "\\",
                "\"\"\"", "0x", "1e", "<", "<<<", "&", "[](", "**", "```", "~~~",
                "--[[", "]]", "\u{200F}\u{202E}", "﷽", "🇮🇱🇸🇦", "a\u{0301}b", "\t\t",
                // Raw-text and fence edges: unterminated, empty, malformed.
                "<script>", "</script>", "<script/>", "<script></script>", "<script",
                "<style>", "<script><script>", "<SCRIPT>", "<script>\"", "<script>/*",
                "```swift", "```html", "```js\n<script>", "~~~swift", "```swift\n```"
            ]
            for language in Languages.all {
                for sample in nasty {
                    _ = tokenizeAll(sample, language)
                    _ = tokenizeAll(sample + "\n" + sample, language)
                }
            }
            expectTrue(true, "reached the end without hanging")
        }
    }
}
