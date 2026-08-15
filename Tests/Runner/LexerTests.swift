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
            let tokens = tokenizeAll(#"{"name": "jot", "count": 3}"#, json)
            expectEqual(kindOf(tokens, #""name""#), .property)
            expectEqual(kindOf(tokens, #""jot""#), .string)
            expectEqual(kindOf(tokens, "3"), .number)
        }

        test("yaml keys read as properties") {
            let tokens = tokenizeAll("name: jot\nreplicas: 3", yaml)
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
                "--[[", "]]", "\u{200F}\u{202E}", "﷽", "🇮🇱🇸🇦", "a\u{0301}b", "\t\t"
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
