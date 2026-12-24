import CryptoKit
import Foundation

enum LineEnding: UInt8 {
    case lf
    case crlf
    case cr

    var literal: String {
        switch self {
        case .lf: return "\n"
        case .crlf: return "\r\n"
        case .cr: return "\r"
        }
    }
}

/// The terminators of a document whose buffer only ever holds `\n`.
///
/// Nearly every file uses one throughout. For the ones that do not, each line's
/// own terminator is remembered, so editing one line leaves the others' bytes
/// exactly as they were.
struct LineEndings: Equatable {
    /// The most common terminator, given to lines that have none to keep.
    var dominant: LineEnding = .lf
    /// One entry per `\n` in the saved text, or nil when they are all `dominant`.
    var individual: [LineEnding]?

    /// Separates a text from its terminators.
    static func normalize(_ text: String) -> (text: String, endings: LineEndings) {
        var text = text
        text.makeContiguousUTF8()
        guard text.utf8.contains(0x0D) else { return (text, LineEndings()) }

        var output: [UInt8] = []
        var found: [LineEnding] = []
        output.reserveCapacity(text.utf8.count)
        var pendingCR = false
        for byte in text.utf8 {
            if pendingCR {
                pendingCR = false
                output.append(0x0A)
                if byte == 0x0A { found.append(.crlf); continue }
                found.append(.cr)
            }
            switch byte {
            case 0x0D: pendingCR = true
            case 0x0A: output.append(byte); found.append(.lf)
            default: output.append(byte)
            }
        }
        if pendingCR { output.append(0x0A); found.append(.cr) }

        var counts = [0, 0, 0]
        for ending in found { counts[Int(ending.rawValue)] += 1 }
        let most = counts.max() ?? 0
        let dominant = found.first { counts[Int($0.rawValue)] == most } ?? .lf
        return (String(decoding: output, as: UTF8.self),
                LineEndings(dominant: dominant, individual: most == found.count ? nil : found))
    }

    /// The terminators for `text`, an edited version of the `saved` text these
    /// belong to. Lines that survive the edit keep theirs.
    func realigned(from saved: String, to text: String) -> LineEndings {
        guard let individual else { return self }
        let old = saved.split(separator: "\n", omittingEmptySubsequences: false)
        let new = text.split(separator: "\n", omittingEmptySubsequences: false)
        let matches = LineAlignment(old: old, new: new).matches

        var result: [LineEnding] = []
        result.reserveCapacity(new.count - 1)
        for line in 0..<(new.count - 1) {
            if let source = matches[line], source < individual.count {
                result.append(individual[source])
            } else {
                result.append(result.last ?? dominant)
            }
        }
        return LineEndings(dominant: dominant, individual: result)
    }

    /// `text` with its terminators put back.
    func apply(to text: String) -> String {
        guard let individual else {
            return dominant == .lf ? text
                : text.replacingOccurrences(of: "\n", with: dominant.literal)
        }
        var output: [UInt8] = []
        output.reserveCapacity(text.utf8.count + individual.count)
        var line = 0
        for byte in text.utf8 {
            guard byte == 0x0A else { output.append(byte); continue }
            output.append(contentsOf: individual[line].literal.utf8)
            line += 1
        }
        return String(decoding: output, as: UTF8.self)
    }
}

/// Pairs the lines of an edited text with the lines they came from.
private struct LineAlignment {
    private let old: [Substring]
    private let new: [Substring]
    /// For each new line, the old one it corresponds to.
    private(set) var matches: [Int?]

    init(old: [Substring], new: [Substring]) {
        self.old = old
        self.new = new
        matches = [Int?](repeating: nil, count: new.count)
        align(0..<old.count, 0..<new.count)
    }

    private mutating func align(_ oldRange: Range<Int>, _ newRange: Range<Int>) {
        var (o, n) = (oldRange, newRange)
        while !o.isEmpty, !n.isEmpty, old[o.lowerBound] == new[n.lowerBound] {
            matches[n.lowerBound] = o.lowerBound
            o = (o.lowerBound + 1)..<o.upperBound
            n = (n.lowerBound + 1)..<n.upperBound
        }
        while !o.isEmpty, !n.isEmpty, old[o.upperBound - 1] == new[n.upperBound - 1] {
            matches[n.upperBound - 1] = o.upperBound - 1
            o = o.lowerBound..<(o.upperBound - 1)
            n = n.lowerBound..<(n.upperBound - 1)
        }
        guard !o.isEmpty, !n.isEmpty else { return }

        // A full diff where it is cheap; for a large rewrite, lines that occur
        // once on each side serve as landmarks to divide it by.
        let isSmall = o.count * n.count <= 250_000
        let anchors = isSmall ? commonLines(o, n) : landmarks(o, n)
        var (nextOld, nextNew) = (o.lowerBound, n.lowerBound)
        for (oldLine, newLine) in anchors + [(o.upperBound, n.upperBound)] {
            let gap = (nextOld..<oldLine, nextNew..<newLine)
            if isSmall || anchors.isEmpty {
                // Rewritten lines take over from the ones they replaced.
                for (a, b) in zip(gap.0, gap.1) { matches[b] = a }
            } else {
                align(gap.0, gap.1)
            }
            if newLine < n.upperBound { matches[newLine] = oldLine }
            (nextOld, nextNew) = (oldLine + 1, newLine + 1)
        }
    }

    private func commonLines(_ o: Range<Int>, _ n: Range<Int>) -> [(Int, Int)] {
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in new[n].difference(from: old[o]) {
            switch change {
            case .remove(let offset, _, _): removed.insert(o.lowerBound + offset)
            case .insert(let offset, _, _): inserted.insert(n.lowerBound + offset)
            }
        }
        return Array(zip(o.filter { !removed.contains($0) }, n.filter { !inserted.contains($0) }))
    }

    private func landmarks(_ o: Range<Int>, _ n: Range<Int>) -> [(Int, Int)] {
        func unique(_ lines: [Substring], _ range: Range<Int>) -> [Substring: Int] {
            var seen: [Substring: Int] = [:]
            for line in range { seen[lines[line]] = seen[lines[line]] == nil ? line : -1 }
            return seen.filter { $0.value >= 0 }
        }
        let inOld = unique(old, o)
        let pairs = unique(new, n)
            .compactMap { text, line in inOld[text].map { ($0, line) } }
            .sorted { $0.1 < $1.1 }

        // Longest run of pairs in the same order on both sides.
        var tails: [Int] = []
        var previous = [Int](repeating: -1, count: pairs.count)
        for (index, pair) in pairs.enumerated() {
            var (low, high) = (0, tails.count)
            while low < high {
                let middle = (low + high) / 2
                if pairs[tails[middle]].0 < pair.0 { low = middle + 1 } else { high = middle }
            }
            if low > 0 { previous[index] = tails[low - 1] }
            if low == tails.count { tails.append(index) } else { tails[low] = index }
        }
        var result: [(Int, Int)] = []
        var cursor = tails.last ?? -1
        while cursor >= 0 {
            result.append(pairs[cursor])
            cursor = previous[cursor]
        }
        return result.reversed()
    }
}

/// How a document's characters are stored: the encoding, and the byte order
/// mark in front of them if the file had one.
struct TextFormat: Equatable {
    var encoding: String.Encoding = .utf8
    var byteOrderMark: [UInt8] = []

    /// Nil when some character has no representation. Never substitutes.
    func encode(_ text: String) -> Data? {
        guard let body = text.data(using: encoding, allowLossyConversion: false) else { return nil }
        return byteOrderMark.isEmpty ? body : Data(byteOrderMark) + body
    }
}

/// Why a document was not written. In every case the file on disk and the text
/// in the editor are both exactly as they were.
enum SaveProblem: LocalizedError, Equatable {
    /// The file no longer holds what was last read from it or written to it.
    case changedOnDisk
    /// The file was deleted, moved or renamed.
    case missing
    /// The text has characters the file's encoding cannot represent.
    case notEncodable
    /// The file's bytes cannot be reproduced exactly, so even an unrelated
    /// edit would alter them.
    case inexact
    /// Another tab has the destination open.
    case openElsewhere

    var errorDescription: String? {
        switch self {
        case .changedOnDisk:
            return "The file was changed outside this tab. Neither version has been overwritten."
        case .missing:
            return "The file has been moved, renamed or deleted. Your text is still in this tab."
        case .notEncodable:
            return "The text contains characters that the file’s encoding cannot represent."
        case .inexact:
            return "Saving would convert parts of the file you have not edited."
        case .openElsewhere:
            return "That file is open in another tab."
        }
    }
}

enum TextFile {

    struct Contents {
        var text: String
        var endings: LineEndings
        var format: TextFormat
        var revision: SHA256.Digest
        /// Whether encoding `text` again gives back the very same bytes.
        var isExact: Bool
    }

    /// Which file a path leads to, whatever the path is.
    struct Identity: Equatable {
        var device: dev_t
        var inode: ino_t

        init?(of url: URL) {
            var info = stat()
            guard stat(url.path, &info) == 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    // MARK: - Paths

    /// Follows symbolic links and Finder aliases to the file itself. An atomic
    /// write replaces whatever is at its path, so one aimed at a link would
    /// put a second copy in its place and leave the real file behind.
    static func canonical(_ url: URL) -> URL {
        let resolved = url.resolvingSymlinksInPath()
        let isAlias = (try? resolved.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile ?? false
        guard isAlias, let target = try? URL(resolvingAliasFileAt: resolved, options: .withoutUI) else {
            return resolved
        }
        return target.resolvingSymlinksInPath()
    }

    static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        if canonical(a).path == canonical(b).path { return true }
        guard let identity = Identity(of: a) else { return false }
        return identity == Identity(of: b)
    }

    // MARK: - Reading

    static func read(_ url: URL) throws -> Contents {
        let data = try Data(contentsOf: url)
        guard let contents = decode(data, taggedAs: encodingTag(of: url)) else {
            throw CocoaError(.fileReadUnknownStringEncoding)
        }
        return contents
    }

    static func decode(_ data: Data, taggedAs tag: String.Encoding? = nil) -> Contents? {
        // UTF-32's little-endian mark begins with UTF-16's, so it goes first.
        let marks: [([UInt8], String.Encoding)] = [
            ([0xEF, 0xBB, 0xBF], .utf8),
            ([0xFF, 0xFE, 0x00, 0x00], .utf32LittleEndian),
            ([0x00, 0x00, 0xFE, 0xFF], .utf32BigEndian),
            ([0xFF, 0xFE], .utf16LittleEndian),
            ([0xFE, 0xFF], .utf16BigEndian)
        ]
        var candidates = marks.filter { data.starts(with: $0.0) }
            .map { TextFormat(encoding: $0.1, byteOrderMark: $0.0) }
        if let tag { candidates.append(TextFormat(encoding: tag)) }
        candidates.append(TextFormat(encoding: .utf8))
        candidates.append(TextFormat(encoding: .isoLatin1))

        for format in candidates {
            let body = data.dropFirst(format.byteOrderMark.count)
            guard let decoded = String(data: body, encoding: format.encoding) else { continue }
            let (text, endings) = LineEndings.normalize(decoded)
            return Contents(text: text, endings: endings, format: format,
                            revision: SHA256.hash(data: data),
                            isExact: format.encode(decoded) == data)
        }
        return nil
    }

    // MARK: - Writing

    /// Replaces the file in one step. With `expected`, only if it still holds
    /// that revision: the comparison is of the bytes themselves, since sizes
    /// and timestamps can both survive a change.
    static func write(_ data: Data, format: TextFormat, to url: URL,
                      expecting expected: SHA256.Digest?) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error> = .success(())
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing,
                                       error: &coordinationError) { target in
            result = Result {
                if let expected {
                    let current: Data
                    do {
                        current = try Data(contentsOf: target)
                    } catch CocoaError.fileReadNoSuchFile {
                        throw SaveProblem.missing
                    }
                    // Someone else arriving at the same text is no conflict.
                    if current == data { return }
                    guard SHA256.hash(data: current) == expected else {
                        throw SaveProblem.changedOnDisk
                    }
                }
                try replace(target, with: data, format: format)
            }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }

    private static func replace(_ url: URL, with data: Data, format: TextFormat) throws {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else {
            try data.write(to: url, options: .atomic)
            setEncodingTag(format.encoding, on: url)
            return
        }
        // Unlike a plain atomic write, this carries over the original's
        // permissions, extended attributes and creation date.
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                   appropriateFor: url, create: true)
        defer { try? files.removeItem(at: folder) }
        let staged = folder.appendingPathComponent(url.lastPathComponent)
        try data.write(to: staged)
        _ = try files.replaceItemAt(url, withItemAt: staged)
        // A tag left over from before a conversion would misread the file.
        if format.encoding != .utf8 || encodingTag(of: url) != nil {
            setEncodingTag(format.encoding, on: url)
        }
    }

    // MARK: - Encoding tag

    /// The attribute TextEdit and Foundation record a text file's encoding in,
    /// as `NAME;CFStringEncoding`.
    private static let tagName = "com.apple.TextEncoding"

    private static func encodingTag(of url: URL) -> String.Encoding? {
        var buffer = [UInt8](repeating: 0, count: 256)
        let length = getxattr(url.path, tagName, &buffer, buffer.count, 0, 0)
        guard length > 0,
              let number = String(decoding: buffer[..<length], as: UTF8.self)
                .split(separator: ";").last.flatMap({ UInt32($0) }) else { return nil }
        let encoding = CFStringConvertEncodingToNSStringEncoding(number)
        return encoding == UInt(kCFStringEncodingInvalidId) ? nil : String.Encoding(rawValue: encoding)
    }

    /// Best-effort: some volumes have no extended attributes.
    private static func setEncodingTag(_ encoding: String.Encoding, on url: URL) {
        let number = CFStringConvertNSStringEncodingToEncoding(encoding.rawValue)
        guard let name = CFStringConvertEncodingToIANACharSetName(number) as String? else { return }
        let value = Array("\(name);\(number)".utf8)
        setxattr(url.path, tagName, value, value.count, 0, 0)
    }
}
