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

extension String {
    /// The same text in Swift's own storage. A text view's string otherwise
    /// makes the crossing one character at a time.
    var native: String {
        if utf8.withContiguousStorageIfAvailable({ _ in true }) == true { return self }
        guard let data = (self as NSString).data(using: String.Encoding.utf8.rawValue) else {
            // Half a surrogate pair, which only the slow way puts up with.
            var text = self
            text.makeContiguousUTF8()
            return text
        }
        return String(decoding: data, as: UTF8.self)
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
        var (saved, text) = (saved.native, text.native)
        return saved.withUTF8 { old in
            text.withUTF8 { new in
                LineEndings(dominant: dominant, individual: realign(individual, from: old, to: new))
            }
        }
    }

    /// An edit leaves most of a document as it was, so whole lines that agree
    /// at the start and the end are passed over as bytes, and only what lies
    /// between them is matched up line by line.
    private func realign(_ individual: [LineEnding], from old: UnsafeBufferPointer<UInt8>,
                         to new: UnsafeBufferPointer<UInt8>) -> [LineEnding] {
        let shorter = min(old.count, new.count)
        var (start, head, position) = (0, 0, 0)
        while position < shorter, old[position] == new[position] {
            position += 1
            if old[position - 1] == 0x0A { start = position; head += 1 }
        }
        if position == old.count, position == new.count { return individual }

        // The last line has no terminator, so `tail` counts one per newline met,
        // the one before the first of these lines included.
        var (end, tail) = (0, 0)
        position = 0
        while position < shorter - start, old[old.count - 1 - position] == new[new.count - 1 - position] {
            position += 1
            if old[old.count - position] == 0x0A { end = position; tail += 1 }
        }

        func lines(_ bytes: UnsafeBufferPointer<UInt8>) -> [Substring] {
            String(decoding: bytes[start..<(bytes.count - end)], as: UTF8.self)
                .split(separator: "\n", omittingEmptySubsequences: false)
        }
        let (original, edited) = (lines(old), lines(new))
        let matches = LineAlignment(old: original, new: edited).matches

        var result = Array(individual[..<head])
        result.reserveCapacity(head + edited.count + tail)
        for line in 0..<(tail > 0 ? edited.count : edited.count - 1) {
            if let source = matches[line], head + source < individual.count {
                result.append(individual[head + source])
            } else {
                result.append(result.last ?? dominant)
            }
        }
        // The first of the tail's terminators belongs to the line just done.
        if tail > 1 { result += individual.suffix(tail - 1) }

        // A CR and an LF with nothing between them would be read back as one
        // terminator, and the empty line lost. A file never starts out that
        // way, so it can only come up here, or where this meets the rest.
        let tailIsBlank = tail > 1 && new[new.count - end + 1] == 0x0A
        for line in max(head, 1)..<max(head + edited.count + 1, 2) where line < result.count {
            let index = line - head
            guard index < edited.count ? edited[index].isEmpty : tailIsBlank,
                  result[line - 1] == .cr, result[line] == .lf else { continue }
            // One of the two has to give: the one that was not there before.
            var isNew = false
            if index > 0 {
                isNew = matches[index - 1].map { !original[$0].utf8.elementsEqual(edited[index - 1].utf8) } ?? true
            }
            result[isNew ? line - 1 : line] = .crlf
        }
        return result
    }

    /// `text` with its terminators put back.
    func apply(to text: String) -> String {
        guard let individual else {
            return dominant == .lf ? text
                : text.replacingOccurrences(of: "\n", with: dominant.literal)
        }
        var text = text.native
        var output: [UInt8] = []
        output.reserveCapacity(text.utf8.count + individual.count)
        var line = 0
        text.withUTF8 { bytes in
            for byte in bytes {
                guard byte == 0x0A else { output.append(byte); continue }
                if individual[line] != .lf { output.append(0x0D) }
                if individual[line] != .cr { output.append(0x0A) }
                line += 1
            }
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
    case changedOnDisk(DiskState)
    /// The file was deleted, moved or renamed.
    case missing
    /// The text has characters the file's encoding cannot represent.
    case notEncodable
    /// The file's bytes cannot be reproduced exactly, so even an unrelated
    /// edit would alter them.
    case inexact
    /// Another tab has the destination open.
    case openElsewhere
    /// The document's own path has become a link to some other file.
    case redirected
    /// The destination chosen is a link, and this is the file it leads to.
    case link(to: String)
    /// What was chosen to be replaced is not what is there now.
    case destinationChanged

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
        case .redirected:
            return "A link to a different file is now in its place. Your text is still in this tab."
        case .link(let path):
            return "It leads to “\(path)”, and that is the file that would be replaced."
        case .destinationChanged:
            return "The file you chose to save to was changed in the meantime. Nothing has been written."
        }
    }
}

/// Why something will not be opened as text.
enum OpenProblem: LocalizedError, Equatable {
    case notText, folder, notAFile, brokenLink

    var errorDescription: String? {
        switch self {
        case .notText: return "This file does not appear to contain plain text."
        case .folder: return "This is a folder, not a text file."
        case .notAFile: return "This is not an ordinary file."
        case .brokenLink: return "This is a link, and the file it leads to cannot be found."
        }
    }
}

/// What is at a path. Agreeing to replace a file is agreeing to replace one of
/// these, and not whatever may have come to be there since.
enum DiskState: Equatable {
    case absent
    case revision(SHA256.Digest)
    case unreadable(TextFile.Identity?)

    init(at file: URL) {
        do {
            self = .revision(SHA256.hash(data: try TextFile.data(at: file).bytes))
        } catch CocoaError.fileReadNoSuchFile {
            self = .absent
        } catch {
            self = .unreadable(TextFile.Identity(of: file))
        }
    }
}

/// Where the user has chosen to save, as it was when they chose it.
struct Destination: Equatable {
    /// Past any link.
    var path: String
    var state: DiskState

    init(_ selection: URL) throws {
        let file = try TextFile.resolve(selection)
        path = file.path
        state = DiskState(at: file)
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
        /// In UTF-8 bytes.
        var longestLine: Int
        var size: Int
        /// Of the very file the bytes were read from.
        var identity: Identity?

        var isLarge: Bool { size > TextFile.largeSize || longestLine > TextFile.largeLine }
    }

    /// Past these a document still opens, but only once the user agrees. From
    /// `make bench` on an M1: at 50 MB, half a second to open and 50 ms a
    /// keystroke; on a line of 500,000 characters, half a second a keystroke.
    static let largeSize = 50 << 20
    static let largeLine = 500_000

    /// Which file a path leads to, whatever the path is.
    struct Identity: Equatable {
        var device: dev_t
        var inode: ino_t

        init?(of url: URL, followingLinks: Bool = true) {
            var info = stat()
            guard (followingLinks ? stat(url.path, &info) : lstat(url.path, &info)) == 0 else { return nil }
            self.init(info)
        }

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
        }
    }

    // MARK: - Paths

    /// Follows symbolic links and Finder aliases to the file itself. An atomic
    /// write replaces whatever is at its path, so one aimed at a link would
    /// put a second copy in its place and leave the real file behind.
    ///
    /// Documents are opened by this path and keep it, so a link pointed
    /// somewhere else later does not take their saves with it.
    static func resolve(_ url: URL) throws -> URL {
        var file = url.resolvingSymlinksInPath()
        // An alias can lead to another link, but not for ever.
        for _ in 0..<8 {
            guard isLink(file) else {
                // A symbolic link to nothing resolves all the same.
                if isLink(url), Identity(of: file) == nil { throw OpenProblem.brokenLink }
                return file
            }
            guard let target = try? URL(resolvingAliasFileAt: file, options: [.withoutUI, .withoutMounting])
            else { break }
            file = target.resolvingSymlinksInPath()
        }
        throw OpenProblem.brokenLink
    }

    static func canonical(_ url: URL) -> URL {
        (try? resolve(url)) ?? url.resolvingSymlinksInPath()
    }

    /// Whether the last part of the path is itself a symbolic link or an alias.
    static func isLink(_ url: URL) -> Bool {
        // A fresh URL: they remember what they were asked before.
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isAliasFileKey])
        return values?.isAliasFile ?? false
    }

    static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        let (a, b) = (canonical(a), canonical(b))
        if a.path == b.path { return true }
        guard let identity = Identity(of: a) else { return false }
        return identity == Identity(of: b)
    }

    // MARK: - Reading

    static func read(_ file: URL) throws -> Contents {
        let (bytes, identity) = try data(at: file)
        var contents = try contents(of: bytes, at: file)
        contents.identity = identity
        return contents
    }

    /// The bytes of an ordinary file, and which file that was. Anything else is
    /// turned away, and without waiting: opening a pipe would otherwise hang
    /// until someone wrote to it.
    static func data(at file: URL) throws -> (bytes: Data, identity: Identity) {
        func check(_ info: stat) throws {
            switch info.st_mode & S_IFMT {
            case S_IFREG: break
            case S_IFDIR: throw OpenProblem.folder
            default: throw OpenProblem.notAFile
            }
        }
        func failure(_ code: Int32) -> Error {
            let reason: CocoaError.Code
            switch code {
            case ENOENT, ENOTDIR: reason = .fileReadNoSuchFile
            case EACCES, EPERM: reason = .fileReadNoPermission
            default: reason = .fileReadUnknown
            }
            return CocoaError(reason, userInfo: [
                NSFilePathErrorKey: file.path,
                NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(code))
            ])
        }
        var info = stat()
        guard stat(file.path, &info) == 0 else { throw failure(errno) }
        try check(info)
        let descriptor = open(file.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw failure(errno) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard fstat(descriptor, &info) == 0 else { throw failure(errno) }
        try check(info)
        return (try handle.readToEnd() ?? Data(), Identity(info))
    }

    static func size(of file: URL) -> Int {
        var info = stat()
        return stat(file.path, &info) == 0 ? Int(info.st_size) : 0
    }

    static func contents(of data: Data, at file: URL) throws -> Contents {
        guard let contents = decode(data, taggedAs: encodingTag(of: file)) else {
            throw OpenProblem.notText
        }
        return contents
    }

    /// Latin-1 gives every byte a meaning, so that something decodes does not
    /// make it text. Judged on the decoded characters, whatever the encoding:
    ///
    /// - any NUL means binary, the rule `grep` and `git` use;
    /// - so do other control characters, where they are more than one character in
    ///   twenty. A few are normal: escape sequences in a log, a form feed in old source;
    /// - a PDF can be made of nothing but printable characters, so it goes by
    ///   its signature, with the `startxref` that every one ends with. Without
    ///   that it could be someone's notes on the format.
    ///
    /// The bytes 80–9F do not count, being letters and quotes in the Windows
    /// and Mac encodings. What this gets wrong: a text file with a stray NUL is
    /// refused, even one saved from here, as is UTF-16 with neither mark nor tag, and a binary format
    /// written in printable characters is let through.
    private static func examine(_ text: inout String) -> (isText: Bool, longestLine: Int) {
        if text.hasPrefix("%PDF-"), text.contains("startxref") { return (false, 0) }
        return text.withUTF8 { bytes in
            var (controls, characters, line, longest) = (0, 0, 0, 0)
            for byte in bytes {
                line += 1
                if byte & 0xC0 != 0x80 { characters += 1 }
                guard byte < 0x20 || byte == 0x7F else { continue }
                switch byte {
                case 0: return (false, 0)
                case 0x0A: longest = max(longest, line - 1); line = 0
                case 0x08, 0x09, 0x0B, 0x0C, 0x0D, 0x1B: break
                default: controls += 1
                }
            }
            return (controls * 20 <= characters, max(longest, line))
        }
    }

    /// Nil if the bytes are not those of a text.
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
            var (text, endings) = LineEndings.normalize(decoded)
            let (isText, longestLine) = examine(&text)
            guard isText else { return nil }
            return Contents(text: text, endings: endings, format: format,
                            revision: SHA256.hash(data: data),
                            isExact: format.encode(decoded) == data,
                            longestLine: longestLine, size: data.count)
        }
        return nil
    }

    // MARK: - Writing

    /// Replaces the file in one step, only if what is there now is one of
    /// `expected`. The comparison is of the bytes themselves, since sizes and
    /// timestamps can both survive a change.
    ///
    /// Creating a file is safe against another program doing so at the same
    /// moment. Replacing one leaves an instant between the look and the swap:
    /// only programs that coordinate their writes are kept out of that.
    static func write(_ data: Data, format: TextFormat, to url: URL, expecting expected: [DiskState]) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error> = .success(())
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing,
                                       error: &coordinationError) { target in
            result = Result {
                // The path was followed to its end before this, so a link here
                // has only just appeared. Replacing it would destroy it.
                guard !isLink(target) else { throw SaveProblem.redirected }
                let current = DiskState(at: target)
                // Someone else arriving at the same text is no conflict.
                if current == .revision(SHA256.hash(data: data)) { return }
                guard expected.contains(current) else {
                    // Not known to have changed; say what is in the way.
                    if case .unreadable = current { _ = try self.data(at: target) }
                    throw current == .absent ? SaveProblem.missing : .changedOnDisk(current)
                }
                if current == .absent {
                    try create(target, with: data, format: format)
                } else {
                    try replace(target, with: data, format: format)
                }
            }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }

    /// Puts a whole file where there is none, or throws if there is one.
    private static func create(_ url: URL, with data: Data, format: TextFormat) throws {
        let files = FileManager.default
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                   appropriateFor: url.deletingLastPathComponent(), create: true)
        defer { try? files.removeItem(at: folder) }
        let staged = folder.appendingPathComponent(url.lastPathComponent)
        try data.write(to: staged)
        setEncodingTag(format.encoding, on: staged)
        guard renamex_np(staged.path, url.path, UInt32(RENAME_EXCL)) != 0 else { return }
        if errno != EEXIST {
            // Not every volume can rename that way. This is as exclusive, only
            // not in one step.
            do {
                try data.write(to: url, options: .withoutOverwriting)
                setEncodingTag(format.encoding, on: url)
                return
            } catch CocoaError.fileWriteFileExists {}
        }
        throw SaveProblem.changedOnDisk(DiskState(at: url))
    }

    private static func replace(_ url: URL, with data: Data, format: TextFormat) throws {
        let files = FileManager.default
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
