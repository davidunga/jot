import AppKit

/// Owns the line index, the per-line scanner state cache, and the application
/// of colours.
///
/// Colours are written with `NSLayoutManager.setTemporaryAttributes`, which
/// bypasses the text storage entirely: no attribute mutation, no edit
/// notification, no relayout. Combined with tokenizing only the visible
/// lines, re-highlighting a viewport is a fraction of a millisecond.
final class Highlighter {

    let lineIndex = LineIndex()

    var theme: Theme {
        didSet { invalidateStates() }
    }

    var language: Language {
        didSet {
            lexer.language = language
            invalidateStates()
        }
    }

    private let lexer: Lexer
    private weak var textStorage: NSTextStorage?
    private weak var layoutManager: NSLayoutManager?

    /// `states[i]` is the scanner state at the *start* of line `i`.
    private var states: [LineState] = [.initial]
    private var scratch: [unichar] = []

    init(textStorage: NSTextStorage, layoutManager: NSLayoutManager, language: Language, theme: Theme) {
        self.textStorage = textStorage
        self.layoutManager = layoutManager
        self.language = language
        self.theme = theme
        self.lexer = Lexer(language: language)
        reloadDocument()
    }

    // MARK: - Invalidation

    func reloadDocument() {
        guard let storage = textStorage else { return }
        lineIndex.rebuild(storage.string as NSString)
        states = [.initial]
    }

    func invalidateStates() {
        states = [.initial]
    }

    /// Called from the text storage delegate after every edit.
    func textDidChange(editedRange: NSRange, delta: Int) {
        guard let storage = textStorage else { return }
        let text = storage.string as NSString
        let firstLine = lineIndex.update(text, editedRange: editedRange, delta: delta)
        // The state at the start of the first edited line is still correct;
        // everything after it has to be rebuilt.
        let keep = min(firstLine + 1, states.count)
        if keep < states.count {
            states.removeSubrange(keep...)
        }
        if states.isEmpty { states = [.initial] }
    }

    // MARK: - Highlighting

    /// Lines longer than this — minified code, mostly — are left uncoloured.
    /// TextKit lays a line out whole, colours and all, on every keystroke in
    /// it, and past this length that is long enough to feel.
    static var paintedLineLimit = 10_000

    func highlight(charRange: NSRange) {
        guard let storage = textStorage, let layoutManager else { return }
        let text = storage.string as NSString
        let total = text.length
        guard total > 0 else { return }

        let location = min(max(charRange.location, 0), total)
        let length = min(charRange.length, total - location)
        let lineCount = lineIndex.lineCount
        guard lineCount > 0 else { return }

        let firstLine = lineIndex.lineNumber(at: location)
        let lastLine = lineIndex.lineNumber(at: max(location, location + length - 1))

        advanceStates(through: firstLine, text: text, total: total)

        let startOffset = lineIndex.starts[firstLine]
        let endOffset = lastLine + 1 < lineCount ? lineIndex.starts[lastLine + 1] : total
        let span = endOffset - startOffset
        guard span > 0 else { return }

        ensureScratch(span)
        text.getCharacters(&scratch, range: NSRange(location: startOffset, length: span))

        lexer.collect = true
        lexer.reset()

        var state = states[min(firstLine, states.count - 1)]
        scratch.withUnsafeBufferPointer { raw in
            guard let base = raw.baseAddress else { return }
            for line in firstLine...lastLine {
                let content = lineIndex.contentRange(line, totalLength: total)
                let low = content.location - startOffset
                let high = low + content.length
                // Still scanned, for the state it leaves the next line in.
                lexer.collect = content.length <= Self.paintedLineLimit
                if low >= 0 && high <= span {
                    lexer.scanLine(base, from: low, to: high, base: startOffset, state: &state)
                }
                let next = line + 1
                if next < states.count {
                    if states[next] != state {
                        // Downstream cached states are now stale.
                        states.replaceSubrange(next..<states.count, with: [state])
                    }
                } else if next == states.count {
                    states.append(state)
                }
            }
        }

        let paintRange = NSRange(location: startOffset, length: span)
        layoutManager.setTemporaryAttributes([:], forCharacterRange: paintRange)
        for token in lexer.tokens {
            let attributes = theme.attributes(for: token.kind)
            guard !attributes.isEmpty else { continue }
            let end = token.location + token.length
            guard token.location >= 0, end <= total else { continue }
            layoutManager.setTemporaryAttributes(attributes,
                                                 forCharacterRange: NSRange(location: token.location,
                                                                            length: token.length))
        }
    }

    /// Brings the state cache far enough forward that `line`'s starting state
    /// is known. Runs the scanner with token collection off, in bounded chunks
    /// so a jump to the end of a huge file never allocates the whole document.
    private func advanceStates(through line: Int, text: NSString, total: Int) {
        let lineCount = lineIndex.lineCount
        let target = min(line, lineCount - 1)
        if states.isEmpty { states = [.initial] }
        guard states.count <= target else { return }

        lexer.collect = false
        defer { lexer.collect = true }

        let chunkLimit = 128 * 1024
        while states.count <= target {
            let startLine = states.count - 1
            guard startLine >= 0, startLine < lineCount - 1 else { break }
            let startOffset = lineIndex.starts[startLine]

            var endLine = startLine
            while endLine + 1 <= target,
                  endLine + 1 < lineCount,
                  lineIndex.starts[endLine + 1] - startOffset < chunkLimit {
                endLine += 1
            }

            let endOffset = endLine + 1 < lineCount ? lineIndex.starts[endLine + 1] : total
            let span = max(0, endOffset - startOffset)
            ensureScratch(max(span, 1))
            if span > 0 {
                text.getCharacters(&scratch, range: NSRange(location: startOffset, length: span))
            }

            scratch.withUnsafeBufferPointer { raw in
                guard let base = raw.baseAddress else { return }
                for currentLine in startLine...endLine {
                    var state = states[currentLine]
                    let content = lineIndex.contentRange(currentLine, totalLength: total)
                    let low = content.location - startOffset
                    let high = low + content.length
                    if low >= 0 && high <= span {
                        lexer.scanLine(base, from: low, to: high, base: startOffset, state: &state)
                    }
                    states.append(state)
                }
            }
        }
    }

    private func ensureScratch(_ size: Int) {
        if scratch.count < size {
            scratch = [unichar](repeating: 0, count: max(size, 4096))
        }
    }
}
