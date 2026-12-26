import Foundation

@inline(__always)
func u16(_ s: String) -> [UInt16] { Array(s.utf16) }

/// A multi-line string literal: `"""..."""`, `'''...'''`, JS template literals.
struct MultiString {
    let open: [UInt16]
    let close: [UInt16]
    let escapes: Bool
    let kind: TokenKind

    init(_ open: String, _ close: String? = nil, escapes: Bool = true, kind: TokenKind = .string) {
        self.open = u16(open)
        self.close = u16(close ?? open)
        self.escapes = escapes
        self.kind = kind
    }
}

/// A markup element whose body is another language: `<script>` holds
/// JavaScript, `<style>` holds CSS. The body is raw text as far as the markup
/// scanner is concerned, so it is handed to the named language's scanner and
/// ends at the element's closing tag.
struct Injection {
    /// Lowercase element name; compared folding ASCII case.
    let tag: [UInt16]
    /// `</script`, precomputed so the raw-text scan looks for it directly.
    let close: [UInt16]
    let languageID: String

    init(_ tag: String, _ languageID: String) {
        let lowered = tag.lowercased()
        self.tag = u16(lowered)
        self.close = u16("</" + lowered)
        self.languageID = languageID
    }
}

/// How a file is scanned. Most languages share the generic C-family-ish
/// tokenizer; markup and Markdown are different enough to need their own.
/// `plain` is the absence of a language, not a language whose rules happen to
/// be empty — running the code scanner over prose colours its punctuation,
/// numbers and any word followed by a bracket.
enum ScanStyle {
    case plain
    case code
    case markup
    case markdown
}

struct Language {
    var id: String
    var name: String
    var extensions: Set<String> = []
    var filenames: Set<String> = []
    var style: ScanStyle = .code

    var lineComments: [[UInt16]] = []
    var docLineComment: [UInt16]? = nil
    var blockOpen: [UInt16]? = nil
    var blockClose: [UInt16]? = nil
    var blockNested = false

    /// Single-line quote characters, honouring `\` escapes.
    var quotes: [UInt16] = []
    var multiStrings: [MultiString] = []

    /// Elements whose bodies are scanned by another language. Markup only.
    var injections: [Injection] = []

    var keywords: Set<String> = []
    var types: Set<String> = []
    var constants: Set<String> = []

    /// `@` in Swift/Java/Python, `#` in Rust attributes.
    var attributeSigils: [UInt16] = []
    /// `#` starting a preprocessor directive at the head of a line.
    var preprocessorSigil: UInt16? = nil

    /// Extra characters that may appear inside an identifier, e.g. `$` in JS,
    /// `-` in CSS and Lisp.
    var identifierExtras: Set<UInt16> = []

    /// `Foo` reads as a type in Swift/Rust/Go/TS but not in Python or C.
    var capitalizedAreTypes = false
    /// `key:` reads as a property in YAML, CSS, JS object literals.
    var identBeforeColonIsProperty = false
    /// `"key":` reads as a property in JSON.
    var stringBeforeColonIsProperty = false

    /// Indentation is spaces here whatever the preference says. YAML is the
    /// case that matters: a tab in its indentation is a parse error, not a
    /// style choice.
    var forbidsTabIndent = false
    var commentPrefix: String? = nil
    /// A line ending in `:` opens an indented block. True where indentation
    /// *is* the block structure — Python, YAML — and false in brace languages,
    /// where a trailing colon marks a `case` label or a key and the block it
    /// belongs to is delimited by something else.
    var colonOpensBlock = false

    // Precomputed for the hot loop.
    fileprivate(set) var maxLineCommentLength = 0

    mutating func finalize() {
        maxLineCommentLength = lineComments.map(\.count).max() ?? 0
        if commentPrefix == nil, let first = lineComments.first {
            commentPrefix = String(decoding: first, as: UTF16.self)
        }
    }
}

enum Languages {

    static let all: [Language] = {
        var list = buildAll()
        for i in list.indices { list[i].finalize() }
        return list
    }()

    static let plain: Language = {
        var l = Language(id: "plain", name: "Plain Text")
        l.style = .plain
        l.finalize()
        return l
    }()

    private static let byExtension: [String: Language] = {
        var map: [String: Language] = [:]
        for language in all {
            for ext in language.extensions where map[ext] == nil {
                map[ext] = language
            }
        }
        return map
    }()

    private static let byFilename: [String: Language] = {
        var map: [String: Language] = [:]
        for language in all {
            for name in language.filenames where map[name] == nil {
                map[name] = language
            }
        }
        return map
    }()

    static func named(_ id: String) -> Language? {
        all.first { $0.id == id }
    }

    // MARK: - Injection slots

    /// A language's position in `all`, biased by one so that 0 means "none".
    /// `LineState` caches these across scans, so the mapping has to be stable —
    /// it is, because `all` is built once and never mutated.
    private static let slotByID: [String: UInt8] = {
        var map: [String: UInt8] = [:]
        for (index, language) in all.enumerated() where index < 254 {
            map[language.id] = UInt8(index + 1)
        }
        return map
    }()

    static func slot(forID id: String) -> UInt8 {
        slotByID[id] ?? 0
    }

    static func language(slot: UInt8) -> Language? {
        let index = Int(slot) - 1
        guard index >= 0, index < all.count else { return nil }
        return all[index]
    }

    /// Names a Markdown fence's info string maps to but that are neither a
    /// language id nor one of its file extensions.
    private static let fenceAliases: [String: String] = [
        "node": "javascript", "ecmascript": "javascript",
        "python3": "python", "golang": "go",
        "console": "shell", "shell-session": "shell", "shellscript": "shell", "sh-session": "shell",
        "c++": "cpp", "objective-c": "objc", "obj-c": "objc",
        "postgres": "sql", "postgresql": "sql", "psql": "sql", "sqlite": "sql", "mysql": "sql",
        "docker": "shell", "dockerfile": "shell", "makefile": "shell",
        "vue": "html", "svelte": "html", "jinja": "html", "html5": "html"
    ]

    /// Resolves a fence info word — `swift`, `js`, `c++` — to a slot, or 0 when
    /// it names nothing we can scan.
    static func slot(forFenceInfo info: String) -> UInt8 {
        if let alias = fenceAliases[info], let slot = slotByID[alias] { return slot }
        if let slot = slotByID[info] { return slot }
        // Most short tags are just the extension: `py`, `rs`, `yml`, `kt`.
        if let match = byExtension[info], let slot = slotByID[match.id] { return slot }
        return 0
    }

    static func detect(url: URL?, contents: String?) -> Language {
        if let url {
            let name = url.lastPathComponent
            if let match = byFilename[name] { return match }
            if let match = byFilename[name.lowercased()] { return match }
            let ext = url.pathExtension.lowercased()
            if !ext.isEmpty, let match = byExtension[ext] { return match }
        }
        // Shebang sniffing for extension-less scripts.
        if let contents, contents.hasPrefix("#!") {
            let firstLine = contents.prefix(while: { $0 != "\n" }).lowercased()
            for (needle, id) in [("python", "python"), ("node", "javascript"),
                                 ("bash", "shell"), ("zsh", "shell"), ("sh", "shell"),
                                 ("ruby", "ruby"), ("swift", "swift"), ("lua", "lua")] {
                if firstLine.contains(needle), let match = named(id) { return match }
            }
        }
        return plain
    }

    /// Menu-facing list: every language plus the plain-text fallback.
    static var selectable: [Language] {
        [plain] + all.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
