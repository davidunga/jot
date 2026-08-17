import AppKit

/// Generates a realistic Swift-ish source file of roughly `lines` lines.
private func syntheticSource(lines: Int) -> String {
    var out = String()
    out.reserveCapacity(lines * 48)
    for i in 0..<lines {
        switch i % 8 {
        case 0: out += "    /// Documentation for item \(i) — שלום\n"
        case 1: out += "    @inlinable func handle\(i)(_ value: Int) throws -> String {\n"
        case 2: out += "        let total = value * 0x1F + \(i)_000 // note\n"
        case 3: out += "        guard total < limit else { throw Failure.overflow(at: \(i)) }\n"
        case 4: out += "        let message = \"item \\(total) of \\(limit)\"\n"
        case 5: out += "        return message.uppercased()\n"
        case 6: out += "    }\n"
        default: out += "\n"
        }
    }
    return out
}

/// An HTML page that is mostly `<script>` and `<style>` — the shape that
/// exercises the injected scanners rather than the markup one.
private func syntheticPage(lines: Int) -> String {
    var out = "<!DOCTYPE html>\n<html>\n<head>\n<style>\n"
    out.reserveCapacity(lines * 48)
    let third = lines / 3
    for i in 0..<third {
        out += ".item-\(i) { color: #\(String(i % 1000, radix: 16)); margin: \(i % 20)px }\n"
    }
    out += "</style>\n</head>\n<body>\n"
    for i in 0..<third {
        out += "  <div class=\"item-\(i)\" data-index=\"\(i)\">row \(i) &amp; more</div>\n"
    }
    out += "<script>\n"
    for i in 0..<third {
        out += "  const item\(i) = { id: \(i), label: `row ${\(i)}` };  // note\n"
    }
    out += "</script>\n</body>\n</html>\n"
    return out
}

/// Tokenizes a whole document line by line and returns the elapsed time.
private func scanWholeDocument(_ text: NSString, _ language: Language,
                               _ index: LineIndex) -> (ms: Double, tokens: Int) {
    var buffer = [unichar](repeating: 0, count: text.length)
    text.getCharacters(&buffer, range: NSRange(location: 0, length: text.length))
    let lexer = Lexer(language: language)
    lexer.collect = true
    var total = 0
    let ms = elapsedMilliseconds {
        var state = LineState.initial
        buffer.withUnsafeBufferPointer { raw in
            guard let base = raw.baseAddress else { return }
            for line in 0..<index.lineCount {
                let content = index.contentRange(line, totalLength: text.length)
                lexer.reset()
                lexer.scanLine(base, from: content.location, to: NSMaxRange(content),
                               base: 0, state: &state)
                total += lexer.tokens.count
            }
        }
    }
    return (ms, total)
}

/// Throughput through an injected region, against the same body scanned
/// natively — the interesting number is the ratio, not the absolute.
private func benchmarkInjection() {
    let page = syntheticPage(lines: 60_000)
    let text = page as NSString
    let megabytes = Double(page.utf8.count) / 1_048_576
    let index = LineIndex()
    index.rebuild(text)

    print("\nBenchmark — synthetic HTML page (script + style injected)")
    print(String(format: "  document: %.2f MB, %d lines", megabytes, index.lineCount))

    let injected = scanWholeDocument(text, Languages.named("html")!, index)
    print(String(format: "  tokenizer, whole document:           %7.2f ms  (%.0f MB/s, %d tokens)",
                 injected.ms, megabytes / (injected.ms / 1000), injected.tokens))

    // The same JavaScript body on its own, to price injection against a plain
    // scan of the language being injected.
    guard let scriptStart = page.range(of: "<script>\n")?.upperBound,
          let scriptEnd = page.range(of: "\n</script>")?.lowerBound else { return }
    let script = String(page[scriptStart..<scriptEnd]) as NSString
    let scriptIndex = LineIndex()
    scriptIndex.rebuild(script)
    let native = scanWholeDocument(script, Languages.named("javascript")!, scriptIndex)
    let scriptMB = Double(script.length) / 1_048_576
    print(String(format: "  the same script, scanned natively:   %7.2f ms  (%.0f MB/s)",
                 native.ms, scriptMB / (native.ms / 1000)))
}

func runBenchmark() {
    let language = Languages.named("swift")!
    let lineTarget = 60_000
    let source = syntheticSource(lines: lineTarget)
    let text = source as NSString
    let megabytes = Double(source.utf8.count) / 1_048_576

    print("\nBenchmark — synthetic Swift file")
    print(String(format: "  document: %.2f MB, %d UTF-16 units", megabytes, text.length))

    let index = LineIndex()
    let rebuildMS = elapsedMilliseconds { index.rebuild(text) }
    print(String(format: "  line index, full rebuild:            %7.2f ms  (%d lines)",
                 rebuildMS, index.lineCount))

    // Per-keystroke incremental index maintenance, measured near the middle of
    // the document where the tail shift is largest.
    let mutable = NSMutableString(string: source)
    let liveIndex = LineIndex()
    liveIndex.rebuild(mutable)
    let insertAt = mutable.length / 2
    let keystrokes = 2_000
    let keystrokeMS = elapsedMilliseconds {
        for k in 0..<keystrokes {
            mutable.replaceCharacters(in: NSRange(location: insertAt + k, length: 0), with: "x")
            liveIndex.update(mutable,
                             editedRange: NSRange(location: insertAt + k, length: 1),
                             delta: 1)
        }
    }
    print(String(format: "  line index, per keystroke:           %7.4f ms  (%d edits)",
                 keystrokeMS / Double(keystrokes), keystrokes))

    // Raw tokenizer throughput over the whole document.
    var buffer = [unichar](repeating: 0, count: text.length)
    text.getCharacters(&buffer, range: NSRange(location: 0, length: text.length))
    let lexer = Lexer(language: language)
    lexer.collect = true
    var tokenTotal = 0
    let scanMS = elapsedMilliseconds {
        var state = LineState.initial
        buffer.withUnsafeBufferPointer { raw in
            guard let base = raw.baseAddress else { return }
            for line in 0..<index.lineCount {
                let content = index.contentRange(line, totalLength: text.length)
                lexer.reset()
                lexer.scanLine(base, from: content.location, to: NSMaxRange(content),
                               base: 0, state: &state)
                tokenTotal += lexer.tokens.count
            }
        }
    }
    print(String(format: "  tokenizer, whole document:           %7.2f ms  (%.0f MB/s, %d tokens)",
                 scanMS, megabytes / (scanMS / 1000), tokenTotal))

    // What actually happens on screen: colour one viewport's worth of lines.
    let storage = NSTextStorage(string: source)
    let layoutManager = NSLayoutManager()
    let container = NSTextContainer(size: NSSize(width: 1_200, height: 10_000_000))
    layoutManager.addTextContainer(container)
    storage.addLayoutManager(layoutManager)
    let highlighter = Highlighter(textStorage: storage, layoutManager: layoutManager,
                                  language: language, theme: .dark)

    let viewportLines = 60
    let startLine = 200
    let viewportRange = NSRange(
        location: highlighter.lineIndex.starts[startLine],
        length: highlighter.lineIndex.starts[startLine + viewportLines]
            - highlighter.lineIndex.starts[startLine]
    )
    highlighter.highlight(charRange: viewportRange)   // warm the state cache

    let repeats = 200
    let viewportMS = elapsedMilliseconds {
        for _ in 0..<repeats {
            highlighter.highlight(charRange: viewportRange)
        }
    }
    print(String(format: "  highlight one viewport (%d lines):   %7.4f ms",
                 viewportLines, viewportMS / Double(repeats)))

    // Cold jump to the end of the file: the state cache has to be filled from
    // the top before the last screen can be coloured.
    let coldHighlighter = Highlighter(textStorage: storage, layoutManager: layoutManager,
                                      language: language, theme: .dark)
    let lastLine = coldHighlighter.lineIndex.lineCount - 1
    let tailRange = coldHighlighter.lineIndex.contentRange(max(0, lastLine - viewportLines),
                                                           totalLength: storage.length)
    let coldMS = elapsedMilliseconds {
        coldHighlighter.highlight(charRange: tailRange)
    }
    print(String(format: "  cold jump to end of file:            %7.2f ms", coldMS))

    benchmarkInjection()
}
