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
}
