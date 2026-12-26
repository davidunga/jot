import Foundation

struct Token {
    var location: Int
    var length: Int
    var kind: TokenKind
}

/// Scanner state carried across a line boundary. Small and `Equatable` so the
/// highlighter can stop re-scanning as soon as state stops changing.
///
/// The first three fields belong to the host language. The rest describe an
/// *injected* region — a `<script>` body, a fenced Markdown block — whose text
/// is scanned by a second language. One level of nesting is enough for every
/// case that occurs in practice, so the injected scanner's own state lives in
/// fixed `inner*` fields rather than a stack.
struct LineState: Equatable {
    enum Mode: UInt8 {
        case normal
        case blockComment
        case multiString
        case markupTag
        case fencedCode
        /// A markup element whose body is not markup: `<script>`, `<style>`.
        case rawText
    }

    var mode: Mode = .normal
    var depth: UInt16 = 0
    /// Index into `Language.multiStrings`, or an encoded Markdown fence.
    var index: UInt16 = 0

    /// Language being injected, as `1 + index` into `Languages.all`; 0 for none.
    var slot: UInt8 = 0
    /// Element driving a raw-text region, as `1 + index` into the host's
    /// `injections`; 0 outside markup. Kept so the scan for the closing tag
    /// looks for *that* element and is not ended early by an unrelated one.
    var rawTag: UInt8 = 0

    /// The injected scanner's own `mode` / `index` / `depth`.
    var innerMode: Mode = .normal
    var innerIndex: UInt8 = 0
    var innerDepth: UInt8 = 0

    static let initial = LineState()

    /// Drops any injected region, leaving the host state alone.
    @inline(__always)
    mutating func clearInjection() {
        slot = 0
        rawTag = 0
        innerMode = .normal
        innerIndex = 0
        innerDepth = 0
    }
}

// ASCII code units used throughout the scanner.
private let cTab: UInt16 = 0x09
private let cLF: UInt16 = 0x0A
private let cCR: UInt16 = 0x0D
private let cSpace: UInt16 = 0x20
private let cBang: UInt16 = 0x21
private let cHash: UInt16 = 0x23
private let cAmp: UInt16 = 0x26
private let cLParen: UInt16 = 0x28
private let cStar: UInt16 = 0x2A
private let cPlus: UInt16 = 0x2B
private let cDash: UInt16 = 0x2D
private let cDot: UInt16 = 0x2E
private let cSlash: UInt16 = 0x2F
private let cZero: UInt16 = 0x30
private let cNine: UInt16 = 0x39
private let cColon: UInt16 = 0x3A
private let cLT: UInt16 = 0x3C
private let cEquals: UInt16 = 0x3D
private let cGT: UInt16 = 0x3E
private let cQuestion: UInt16 = 0x3F
private let cUpperA: UInt16 = 0x41
private let cUpperZ: UInt16 = 0x5A
private let cLBracket: UInt16 = 0x5B
private let cBackslash: UInt16 = 0x5C
private let cRBracket: UInt16 = 0x5D
private let cUnderscore: UInt16 = 0x5F
private let cBacktick: UInt16 = 0x60
private let cLowerA: UInt16 = 0x61
private let cLowerZ: UInt16 = 0x7A
private let cTilde: UInt16 = 0x7E

/// A single-pass, line-at-a-time tokenizer. It never allocates per token
/// beyond the output array, and keyword lookup builds a stack-allocated
/// small `String` so common identifiers cost no heap traffic.
final class Lexer {

    /// The document's own language.
    var language: Language {
        get { host }
        set {
            host = newValue
            active = newValue
            cachedSlot = 0
        }
    }

    var collect = true
    private(set) var tokens: [Token] = []

    private var host: Language
    /// The language whose rules the scanners currently apply. Equal to `host`
    /// outside an injected region. Stored rather than computed so the hot loop
    /// keeps reading a plain property.
    private var active: Language

    /// True while an injected scanner is running. Injections are one level
    /// deep: a `<script>` inside a fenced Markdown block is scanned as
    /// JavaScript, but nothing inside *it* injects further.
    private var injecting = false

    /// One-entry memo for `Languages.all[slot - 1]`, so a raw-text region does
    /// not copy a `Language` out of the table on every line.
    private var cachedSlot: UInt8 = 0
    private var cachedLanguage = Languages.plain

    init(language: Language) {
        self.host = language
        self.active = language
        tokens.reserveCapacity(256)
    }

    func reset() {
        tokens.removeAll(keepingCapacity: true)
    }

    // MARK: - Entry point

    /// Scans `[from, to)` of `buffer` as one line. `base` is the absolute
    /// UTF-16 offset of `buffer[0]`.
    func scanLine(_ buffer: UnsafePointer<UInt16>, from: Int, to: Int, base: Int, state: inout LineState) {
        switch active.style {
        case .plain:
            scanPlain(buffer, from, to, base)
        case .code:
            scanCode(buffer, from, to, base, &state)
        case .markup:
            scanMarkup(buffer, from, to, base, &state)
        case .markdown:
            scanMarkdown(buffer, from, to, base, &state)
        }
    }

    // MARK: - Injection

    /// Scans `[from, to)` with the language named by `state.slot`, threading the
    /// injected scanner's state through the `inner*` fields. A no-op if the slot
    /// names nothing, which leaves the region uncoloured rather than mis-coloured.
    private func scanInjected(_ b: UnsafePointer<UInt16>, _ from: Int, _ to: Int,
                              _ base: Int, _ state: inout LineState) {
        guard from < to, state.slot != 0 else { return }

        if state.slot != cachedSlot {
            guard let resolved = Languages.language(slot: state.slot) else {
                state.clearInjection()
                return
            }
            cachedLanguage = resolved
            cachedSlot = state.slot
        }

        var inner = LineState(mode: state.innerMode,
                              depth: UInt16(state.innerDepth),
                              index: UInt16(state.innerIndex))

        let outer = active
        active = cachedLanguage
        injecting = true
        switch active.style {
        case .plain:
            scanPlain(b, from, to, base)
        case .code:
            scanCode(b, from, to, base, &inner)
        case .markup:
            scanMarkup(b, from, to, base, &inner)
        case .markdown:
            scanMarkdown(b, from, to, base, &inner)
        }
        injecting = false
        active = outer

        state.innerMode = inner.mode
        state.innerDepth = UInt8(clamping: inner.depth)
        state.innerIndex = UInt8(clamping: inner.index)
    }

    // MARK: - Helpers

    @inline(__always)
    private func emit(_ location: Int, _ length: Int, _ kind: TokenKind) {
        if collect && length > 0 {
            tokens.append(Token(location: location, length: length, kind: kind))
        }
    }

    @inline(__always)
    private func matches(_ b: UnsafePointer<UInt16>, _ i: Int, _ end: Int, _ pattern: [UInt16]) -> Bool {
        let n = pattern.count
        if n == 0 || i + n > end { return false }
        for k in 0..<n where b[i + k] != pattern[k] { return false }
        return true
    }

    /// As `matches`, but folding ASCII case. Element names are case-insensitive
    /// in HTML — `<SCRIPT>` opens the same raw-text region as `<script>` — so
    /// the injection patterns are stored lowercase and compared this way.
    @inline(__always)
    private func matchesFoldingCase(_ b: UnsafePointer<UInt16>, _ i: Int, _ end: Int,
                                    _ pattern: [UInt16]) -> Bool {
        let n = pattern.count
        if n == 0 || i + n > end { return false }
        for k in 0..<n {
            var c = b[i + k]
            if c >= cUpperA && c <= cUpperZ { c |= 0x20 }
            if c != pattern[k] { return false }
        }
        return true
    }

    /// The host injection whose element name is exactly `[lo, hi)`, if any.
    private func injectionIndex(_ b: UnsafePointer<UInt16>, _ lo: Int, _ hi: Int) -> Int? {
        let n = hi - lo
        guard n > 0 else { return nil }
        for (k, injection) in host.injections.enumerated()
        where injection.tag.count == n && matchesFoldingCase(b, lo, hi, injection.tag) {
            return k
        }
        return nil
    }

    /// Non-ASCII is treated as word material so that Hebrew, Arabic, CJK and
    /// the rest survive scanning intact — but *not* the bidi controls. Letting
    /// an invisible RLO be absorbed into an identifier would both hide it from
    /// the tokenizer and silently break keyword matching for the word it
    /// attached itself to.
    @inline(__always)
    private func isWordScalar(_ c: UInt16) -> Bool {
        c < 0x061C || !BiDi.isControl(UInt32(c))
    }

    @inline(__always)
    private func isIdentifierStart(_ c: UInt16) -> Bool {
        if c < 0x80 {
            return (c >= cUpperA && c <= cUpperZ) || (c >= cLowerA && c <= cLowerZ)
                || c == cUnderscore || active.identifierExtras.contains(c)
        }
        return isWordScalar(c)
    }

    @inline(__always)
    private func isIdentifierContinue(_ c: UInt16) -> Bool {
        if c < 0x80 {
            return (c >= cUpperA && c <= cUpperZ) || (c >= cLowerA && c <= cLowerZ)
                || (c >= cZero && c <= cNine) || c == cUnderscore
                || active.identifierExtras.contains(c)
        }
        return isWordScalar(c)
    }

    @inline(__always)
    private func isSpace(_ c: UInt16) -> Bool {
        c == cSpace || c == cTab || c == cLF || c == cCR
    }

    @inline(__always)
    private func isOperatorChar(_ c: UInt16) -> Bool {
        switch c {
        case cPlus, cDash, cStar, cSlash, 0x25, cEquals, cLT, cGT, cBang,
             0x26, 0x7C, 0x5E, cTilde, cQuestion:
            return true
        default:
            return false
        }
    }

    @inline(__always)
    private func isPunctuationChar(_ c: UInt16) -> Bool {
        switch c {
        case cLParen, 0x29, cLBracket, cRBracket, 0x7B, 0x7D, 0x2C, 0x3B, cColon, cDot, 0x40, cHash, cBackslash:
            return true
        default:
            return false
        }
    }

    /// Keyword / type / constant lookup. Only ASCII identifiers up to 32 units
    /// are considered; anything else is plain by construction.
    private func classify(_ b: UnsafePointer<UInt16>, _ lo: Int, _ hi: Int) -> TokenKind {
        let n = hi - lo
        if n == 0 || n > 32 { return .plain }
        for k in lo..<hi where b[k] > 127 { return .plain }

        return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: n) { scratch -> TokenKind in
            for k in 0..<n {
                scratch[k] = UInt8(truncatingIfNeeded: b[lo + k])
            }
            // 15 bytes or fewer stay inline in the String — no allocation.
            let word = String(decoding: scratch, as: UTF8.self)
            if active.keywords.contains(word) { return .keyword }
            if active.types.contains(word) { return .type }
            if active.constants.contains(word) { return .constant }
            return .plain
        }
    }

    // MARK: - Plain text

    /// Nothing here is syntax, so nothing here gets a colour — with one
    /// exception. The invisible directional controls are flagged whatever the
    /// document claims to be: an unpaired RLO reorders a line of prose exactly
    /// as thoroughly as it reorders a line of code.
    private func scanPlain(_ b: UnsafePointer<UInt16>, _ lineStart: Int, _ lineEnd: Int, _ base: Int) {
        var i = lineStart
        while i < lineEnd {
            if b[i] >= 0x061C, BiDi.isControl(UInt32(b[i])) {
                emit(base + i, 1, .bidiControl)
            }
            i += 1
        }
    }

    // MARK: - Code

    private func scanCode(_ b: UnsafePointer<UInt16>, _ lineStart: Int, _ lineEnd: Int,
                          _ base: Int, _ state: inout LineState) {
        var i = lineStart

        while i < lineEnd {
            switch state.mode {

            case .blockComment:
                guard let close = active.blockClose else {
                    state.mode = .normal
                    continue
                }
                let start = i
                while i < lineEnd {
                    if active.blockNested, let open = active.blockOpen, matches(b, i, lineEnd, open) {
                        state.depth += 1
                        i += open.count
                        continue
                    }
                    if matches(b, i, lineEnd, close) {
                        i += close.count
                        state.depth = state.depth > 1 ? state.depth - 1 : 0
                        if state.depth == 0 {
                            state.mode = .normal
                            break
                        }
                        continue
                    }
                    i += 1
                }
                emit(base + start, i - start, .comment)

            case .multiString:
                let spec = active.multiStrings[min(Int(state.index), active.multiStrings.count - 1)]
                let start = i
                while i < lineEnd {
                    if spec.escapes, b[i] == cBackslash, i + 1 < lineEnd {
                        i += 2
                        continue
                    }
                    if matches(b, i, lineEnd, spec.close) {
                        i += spec.close.count
                        state.mode = .normal
                        state.index = 0
                        break
                    }
                    i += 1
                }
                emit(base + start, i - start, spec.kind)

            case .normal:
                let c = b[i]

                if isSpace(c) { i += 1; continue }

                // Invisible directional controls first: they are >= 0x80 and
                // would otherwise be swallowed into an identifier.
                if c >= 0x061C, BiDi.isControl(UInt32(c)) {
                    emit(base + i, 1, .bidiControl)
                    i += 1
                    continue
                }

                // Block comment opener before line comment: Lua's `--[[`
                // must win over its `--`.
                if let open = active.blockOpen, matches(b, i, lineEnd, open) {
                    emit(base + i, open.count, .comment)
                    i += open.count
                    state.mode = .blockComment
                    state.depth = 1
                    continue
                }

                var consumed = false
                for prefix in active.lineComments where matches(b, i, lineEnd, prefix) {
                    let isDoc = active.docLineComment.map { matches(b, i, lineEnd, $0) } ?? false
                    emit(base + i, lineEnd - i, isDoc ? .docComment : .comment)
                    i = lineEnd
                    consumed = true
                    break
                }
                if consumed { continue }

                for (index, spec) in active.multiStrings.enumerated()
                where matches(b, i, lineEnd, spec.open) {
                    emit(base + i, spec.open.count, spec.kind)
                    i += spec.open.count
                    state.mode = .multiString
                    state.index = UInt16(index)
                    consumed = true
                    break
                }
                if consumed { continue }

                if active.quotes.contains(c) {
                    let start = i
                    i += 1
                    while i < lineEnd {
                        let d = b[i]
                        if d == cBackslash { i += min(2, lineEnd - i); continue }
                        i += 1
                        if d == c { break }
                    }
                    var kind = TokenKind.string
                    if active.stringBeforeColonIsProperty {
                        var j = i
                        while j < lineEnd, b[j] == cSpace || b[j] == cTab { j += 1 }
                        if j < lineEnd, b[j] == cColon { kind = .property }
                    }
                    emit(base + start, i - start, kind)
                    continue
                }

                if c >= cZero && c <= cNine {
                    i = scanNumber(b, i, lineEnd, base)
                    continue
                }

                if let sigil = active.preprocessorSigil, c == sigil,
                   i + 1 < lineEnd, isIdentifierStart(b[i + 1]) {
                    let start = i
                    i += 1
                    while i < lineEnd, isIdentifierContinue(b[i]) { i += 1 }
                    emit(base + start, i - start, .preprocessor)
                    continue
                }

                if active.attributeSigils.contains(c), i + 1 < lineEnd {
                    let next = b[i + 1]
                    if isIdentifierStart(next) {
                        let start = i
                        i += 1
                        while i < lineEnd, isIdentifierContinue(b[i]) { i += 1 }
                        emit(base + start, i - start, .attribute)
                        continue
                    }
                    if next == cLBracket || next == cBang {
                        // Rust's `#[derive]` / `#![feature]`.
                        emit(base + i, 1, .attribute)
                        i += 1
                        continue
                    }
                }

                if isIdentifierStart(c) {
                    let start = i
                    i += 1
                    while i < lineEnd, isIdentifierContinue(b[i]) { i += 1 }
                    var kind = classify(b, start, i)
                    if kind == .plain {
                        if active.capitalizedAreTypes, b[start] >= cUpperA, b[start] <= cUpperZ {
                            kind = .type
                        } else {
                            var j = i
                            while j < lineEnd, b[j] == cSpace || b[j] == cTab { j += 1 }
                            if j < lineEnd {
                                if b[j] == cLParen {
                                    kind = .function
                                } else if b[j] == cColon, active.identBeforeColonIsProperty {
                                    kind = .property
                                }
                            }
                        }
                    }
                    emit(base + start, i - start, kind)
                    continue
                }

                if isOperatorChar(c) {
                    let start = i
                    while i < lineEnd, isOperatorChar(b[i]) { i += 1 }
                    emit(base + start, i - start, .operatorToken)
                    continue
                }

                if isPunctuationChar(c) {
                    emit(base + i, 1, .punctuation)
                    i += 1
                    continue
                }

                i += 1

            default:
                state.mode = .normal
            }
        }
    }

    private func scanNumber(_ b: UnsafePointer<UInt16>, _ from: Int, _ lineEnd: Int, _ base: Int) -> Int {
        let start = from
        var i = from + 1
        if b[start] == cZero, i < lineEnd {
            let d = b[i] | 0x20  // fold to lowercase
            if d == 0x78 || d == 0x62 || d == 0x6F { i += 1 }  // x, b, o
        }
        while i < lineEnd {
            let d = b[i]
            if (d >= cZero && d <= cNine) || (d >= cUpperA && d <= cUpperZ)
                || (d >= cLowerA && d <= cLowerZ) || d == cUnderscore {
                i += 1
            } else if d == cDot, i + 1 < lineEnd, b[i + 1] >= cZero, b[i + 1] <= cNine {
                i += 1
            } else if d == cPlus || d == cDash, i > start {
                let previous = b[i - 1] | 0x20
                if previous == 0x65 || previous == 0x70 { i += 1 } else { break }  // e, p
            } else {
                break
            }
        }
        emit(base + start, i - start, .number)
        return i
    }

    // MARK: - Markup (HTML / XML)

    private func scanMarkup(_ b: UnsafePointer<UInt16>, _ lineStart: Int, _ lineEnd: Int,
                            _ base: Int, _ state: inout LineState) {
        var i = lineStart

        while i < lineEnd {
            switch state.mode {

            case .blockComment:
                let close = active.blockClose ?? u16("-->")
                let start = i
                while i < lineEnd {
                    if matches(b, i, lineEnd, close) {
                        i += close.count
                        state.mode = .normal
                        break
                    }
                    i += 1
                }
                emit(base + start, i - start, .comment)

            case .rawText:
                let tag = Int(state.rawTag) - 1
                guard tag >= 0, tag < host.injections.count else {
                    state.mode = .normal
                    state.clearInjection()
                    continue
                }
                let close = host.injections[tag].close
                // The body ends at the first `</name`, which is exactly the
                // rule browsers use: a `</script` inside a JavaScript string
                // really does close the element.
                var stop = i
                while stop < lineEnd {
                    if b[stop] == cLT, matchesFoldingCase(b, stop, lineEnd, close) {
                        // `</scriptfoo>` is not a closing `</script>`. The name
                        // has to end here — or at the line break, since the
                        // tag's `>` may be on the next line.
                        let after = stop + close.count
                        if after >= lineEnd || !isIdentifierContinue(b[after]) { break }
                    }
                    stop += 1
                }
                scanInjected(b, i, stop, base, &state)
                i = stop
                if i < lineEnd {
                    emit(base + i, 2, .punctuation)
                    emit(base + i + 2, close.count - 2, .keyword)
                    i += close.count
                    state.mode = .markupTag
                    state.clearInjection()
                }

            case .markupTag:
                let c = b[i]
                if isSpace(c) { i += 1; continue }
                if c == cGT {
                    emit(base + i, 1, .punctuation)
                    i += 1
                    // A pending raw-text element takes effect here, at the end
                    // of its opening tag — which may be lines below its name.
                    if state.rawTag != 0, state.slot != 0 {
                        state.mode = .rawText
                    } else {
                        state.mode = .normal
                        state.clearInjection()
                    }
                    continue
                }
                if (c == cSlash || c == cQuestion), i + 1 < lineEnd, b[i + 1] == cGT {
                    emit(base + i, 2, .punctuation)
                    i += 2
                    state.mode = .normal
                    // `<script/>` is self-closing: there is no body to inject.
                    state.clearInjection()
                    continue
                }
                if active.quotes.contains(c) {
                    let start = i
                    i += 1
                    while i < lineEnd {
                        let d = b[i]
                        i += 1
                        if d == c { break }
                    }
                    emit(base + start, i - start, .string)
                    continue
                }
                if c == cEquals {
                    emit(base + i, 1, .operatorToken)
                    i += 1
                    continue
                }
                if c >= 0x061C, BiDi.isControl(UInt32(c)) {
                    emit(base + i, 1, .bidiControl)
                    i += 1
                    continue
                }
                if isIdentifierStart(c) {
                    let start = i
                    i += 1
                    while i < lineEnd, isIdentifierContinue(b[i]) || b[i] == cColon || b[i] == cDash { i += 1 }
                    emit(base + start, i - start, .attribute)
                    continue
                }
                i += 1

            default:
                let c = b[i]
                if let open = active.blockOpen, matches(b, i, lineEnd, open) {
                    emit(base + i, open.count, .comment)
                    i += open.count
                    state.mode = .blockComment
                    continue
                }
                if c == cLT {
                    var j = i + 1
                    let closing = j < lineEnd && b[j] == cSlash
                    if closing { j += 1 }
                    if j < lineEnd, isIdentifierStart(b[j]) || b[j] == cBang || b[j] == cQuestion {
                        emit(base + i, j - i, .punctuation)
                        i = j
                        let nameStart = i
                        if b[i] == cBang || b[i] == cQuestion { i += 1 }
                        while i < lineEnd, isIdentifierContinue(b[i]) || b[i] == cColon || b[i] == cDash { i += 1 }
                        emit(base + nameStart, i - nameStart, .keyword)
                        state.mode = .markupTag
                        // Record a pending injection now; it opens once the
                        // tag's `>` arrives. Nested injection is not supported,
                        // so a markup host that is itself injected stays inert.
                        state.clearInjection()
                        if !closing, !injecting, let index = injectionIndex(b, nameStart, i) {
                            let slot = Languages.slot(forID: host.injections[index].languageID)
                            if slot != 0 {
                                state.rawTag = UInt8(index + 1)
                                state.slot = slot
                            }
                        }
                        continue
                    }
                    emit(base + i, 1, .punctuation)
                    i += 1
                    continue
                }
                if c == cAmp {
                    var j = i + 1
                    while j < lineEnd, j - i < 12, isIdentifierContinue(b[j]) || b[j] == cHash { j += 1 }
                    if j < lineEnd, b[j] == 0x3B {
                        emit(base + i, j - i + 1, .escape)
                        i = j + 1
                        continue
                    }
                }
                if c >= 0x061C, BiDi.isControl(UInt32(c)) {
                    emit(base + i, 1, .bidiControl)
                    i += 1
                    continue
                }
                i += 1
            }
        }
    }

    // MARK: - Markdown

    private func scanMarkdown(_ b: UnsafePointer<UInt16>, _ lineStart: Int, _ lineEnd: Int,
                              _ base: Int, _ state: inout LineState) {
        if lineStart >= lineEnd { return }

        if state.mode == .fencedCode {
            let wantsTilde = (state.index & 1) == 1
            let required = Int(state.index >> 1)
            let fenceChar = wantsTilde ? cTilde : cBacktick
            var j = lineStart
            while j < lineEnd, b[j] == cSpace { j += 1 }
            var run = 0
            while j + run < lineEnd, b[j + run] == fenceChar { run += 1 }
            if run >= required && required > 0 {
                emit(base + lineStart, lineEnd - lineStart, .punctuation)
                state.mode = .normal
                state.index = 0
                state.clearInjection()
            } else if state.slot != 0 {
                scanInjected(b, lineStart, lineEnd, base, &state)
            } else {
                emit(base + lineStart, lineEnd - lineStart, .codeSpan)
            }
            return
        }

        var i = lineStart
        while i < lineEnd, b[i] == cSpace || b[i] == cTab { i += 1 }
        let indent = i - lineStart
        guard i < lineEnd else { return }

        // Fence opener.
        if b[i] == cBacktick || b[i] == cTilde {
            let fenceChar = b[i]
            var run = 0
            while i + run < lineEnd, b[i + run] == fenceChar { run += 1 }
            if run >= 3 {
                emit(base + lineStart, lineEnd - lineStart, .punctuation)
                state.mode = .fencedCode
                state.index = UInt16(run << 1) | (fenceChar == cTilde ? 1 : 0)
                state.clearInjection()
                // ```swift — the info string names the language for the body.
                if !injecting { state.slot = fenceSlot(b, i + run, lineEnd) }
                return
            }
        }

        // ATX heading.
        if b[i] == cHash, indent <= 3 {
            var run = 0
            while i + run < lineEnd, b[i + run] == cHash { run += 1 }
            if run <= 6, i + run >= lineEnd || b[i + run] == cSpace {
                emit(base + lineStart, lineEnd - lineStart, .heading)
                return
            }
        }

        // Setext underline / thematic break.
        if b[i] == cEquals || b[i] == cDash || b[i] == cStar {
            let marker = b[i]
            var j = i
            var run = 0
            while j < lineEnd, b[j] == marker || b[j] == cSpace {
                if b[j] == marker { run += 1 }
                j += 1
            }
            if j >= lineEnd && run >= 3 {
                emit(base + lineStart, lineEnd - lineStart, marker == cEquals ? .heading : .punctuation)
                return
            }
        }

        // Block quote.
        if b[i] == cGT {
            var j = i
            while j < lineEnd, b[j] == cGT || b[j] == cSpace { j += 1 }
            emit(base + i, j - i, .punctuation)
            i = j
        }

        // List marker.
        if i < lineEnd {
            if (b[i] == cDash || b[i] == cStar || b[i] == cPlus),
               i + 1 < lineEnd, b[i + 1] == cSpace {
                emit(base + i, 1, .punctuation)
                i += 2
            } else if b[i] >= cZero, b[i] <= cNine {
                var j = i
                while j < lineEnd, b[j] >= cZero, b[j] <= cNine { j += 1 }
                if j < lineEnd, b[j] == cDot || b[j] == 0x29, j + 1 < lineEnd, b[j + 1] == cSpace {
                    emit(base + i, j - i + 1, .punctuation)
                    i = j + 2
                }
            }
        }

        scanMarkdownInline(b, i, lineEnd, base)
    }

    private func scanMarkdownInline(_ b: UnsafePointer<UInt16>, _ from: Int, _ to: Int, _ base: Int) {
        var i = from
        while i < to {
            let c = b[i]

            if c >= 0x061C, BiDi.isControl(UInt32(c)) {
                emit(base + i, 1, .bidiControl)
                i += 1
                continue
            }

            if c == cBacktick {
                var run = 0
                while i + run < to, b[i + run] == cBacktick { run += 1 }
                if let end = findRun(b, i + run, to, cBacktick, exactly: run) {
                    emit(base + i, end - i, .codeSpan)
                    i = end
                } else {
                    i += run
                }
                continue
            }

            if c == cStar || c == cUnderscore {
                var run = 0
                while i + run < to, b[i + run] == c { run += 1 }
                let width = min(run, 2)
                if i + run < to, !isSpace(b[i + run]),
                   let end = findRun(b, i + run, to, c, atLeast: width) {
                    emit(base + i, end - i, width == 2 ? .strong : .emphasis)
                    i = end
                } else {
                    i += run
                }
                continue
            }

            if c == cTilde, i + 1 < to, b[i + 1] == cTilde {
                if let end = findRun(b, i + 2, to, cTilde, atLeast: 2) {
                    emit(base + i, end - i, .comment)
                    i = end
                    continue
                }
            }

            if c == cLBracket || (c == cBang && i + 1 < to && b[i + 1] == cLBracket) {
                let start = i
                var j = c == cBang ? i + 2 : i + 1
                var depth = 1
                while j < to, depth > 0 {
                    if b[j] == cLBracket { depth += 1 }
                    if b[j] == cRBracket { depth -= 1 }
                    j += 1
                }
                if depth == 0, j < to, b[j] == cLParen {
                    var k = j + 1
                    while k < to, b[k] != 0x29 { k += 1 }
                    if k < to {
                        emit(base + start, j - start, .link)
                        emit(base + j, k - j + 1, .codeSpan)
                        i = k + 1
                        continue
                    }
                }
                i = max(j, i + 1)
                continue
            }

            if c == cLT {
                var j = i + 1
                while j < to, b[j] != cGT, !isSpace(b[j]) { j += 1 }
                if j < to, b[j] == cGT, j > i + 1 {
                    emit(base + i, j - i + 1, .link)
                    i = j + 1
                    continue
                }
            }

            i += 1
        }
    }

    /// Reads a fence's info string and resolves it to a language slot.
    /// Only the first word counts, so ```` ```js title="a.js" ```` and
    /// ```` ```{r} ```` both behave.
    private func fenceSlot(_ b: UnsafePointer<UInt16>, _ from: Int, _ to: Int) -> UInt8 {
        var i = from
        while i < to, isSpace(b[i]) || b[i] == 0x7B { i += 1 }  // spaces, `{`

        var word: [UInt8] = []
        word.reserveCapacity(16)
        while i < to, word.count < 24 {
            let c = b[i]
            // Non-ASCII, or anything that ends the word.
            if c > 127 { return 0 }
            switch c {
            case cSpace, cTab, cCR, cLF, 0x2C, 0x7D, cColon, 0x22, 0x27:
                i = to
            default:
                word.append(UInt8(truncatingIfNeeded: (c >= cUpperA && c <= cUpperZ) ? c | 0x20 : c))
                i += 1
            }
        }
        guard !word.isEmpty else { return 0 }
        return Languages.slot(forFenceInfo: String(decoding: word, as: UTF8.self))
    }

    /// Finds the end offset just past a run of `marker` of the requested width.
    private func findRun(_ b: UnsafePointer<UInt16>, _ from: Int, _ to: Int,
                         _ marker: UInt16, exactly: Int = 0, atLeast: Int = 0) -> Int? {
        let target = exactly > 0 ? exactly : atLeast
        guard target > 0 else { return nil }
        var j = from
        while j < to {
            if b[j] == marker {
                var run = 0
                while j + run < to, b[j + run] == marker { run += 1 }
                if exactly > 0 ? run == exactly : run >= target {
                    return j + target
                }
                j += run
            } else {
                j += 1
            }
        }
        return nil
    }
}
