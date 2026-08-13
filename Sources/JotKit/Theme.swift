import AppKit

/// Every span the lexer can produce. Kept as a small contiguous enum so the
/// theme can hold a flat array of attribute dictionaries indexed by rawValue.
enum TokenKind: UInt8, CaseIterable {
    case plain
    case keyword
    case type
    case constant
    case string
    case escape
    case comment
    case docComment
    case number
    case function
    case property
    case operatorToken
    case punctuation
    case attribute
    case preprocessor
    case heading
    case emphasis
    case strong
    case link
    case codeSpan
    case bidiControl
    case invisible
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

struct Theme {
    var name: String
    var isDark: Bool

    var background: NSColor
    var foreground: NSColor
    var caret: NSColor
    var selection: NSColor

    var gutterForeground: NSColor
    var gutterActiveForeground: NSColor

    var chrome: NSColor
    var chromeBorder: NSColor
    var tabActiveBackground: NSColor
    var tabActiveForeground: NSColor
    var tabInactiveForeground: NSColor
    var accent: NSColor
    var muted: NSColor

    var bidiMarker: NSColor
    var bidiMarkerBackground: NSColor

    /// Display-only attributes per token kind. These are applied via
    /// `NSLayoutManager.setTemporaryAttributes`, so they must never change
    /// glyph metrics — `obliqueness` and `strokeWidth` skew/weight the glyphs
    /// without moving them, which keeps highlighting free of relayout.
    private(set) var attributes: [[NSAttributedString.Key: Any]] = []

    fileprivate mutating func buildAttributes(_ palette: [TokenKind: NSColor],
                                              oblique: Set<TokenKind>,
                                              bold: Set<TokenKind>,
                                              underline: Set<TokenKind>) {
        var table = [[NSAttributedString.Key: Any]](repeating: [:], count: TokenKind.allCases.count)
        for kind in TokenKind.allCases {
            var attrs: [NSAttributedString.Key: Any] = [:]
            if let color = palette[kind] { attrs[.foregroundColor] = color }
            if oblique.contains(kind) { attrs[.obliqueness] = 0.18 }
            if bold.contains(kind) { attrs[.strokeWidth] = -3.0 }
            if underline.contains(kind) {
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            if kind == .bidiControl {
                attrs[.backgroundColor] = bidiMarkerBackground
            }
            table[Int(kind.rawValue)] = attrs
        }
        attributes = table
    }

    @inline(__always)
    func attributes(for kind: TokenKind) -> [NSAttributedString.Key: Any] {
        attributes[Int(kind.rawValue)]
    }
}

extension Theme {
    static let dark: Theme = {
        var t = Theme(
            name: "Ink",
            isDark: true,
            background: NSColor(hex: 0x1B1D23),
            foreground: NSColor(hex: 0xC8CCD4),
            caret: NSColor(hex: 0x6EA8FE),
            selection: NSColor(hex: 0x2E4A6B),
            gutterForeground: NSColor(hex: 0x4B515D),
            gutterActiveForeground: NSColor(hex: 0x9AA3B2),
            chrome: NSColor(hex: 0x16181D),
            chromeBorder: NSColor(hex: 0x000000, alpha: 0.45),
            tabActiveBackground: NSColor(hex: 0x1B1D23),
            tabActiveForeground: NSColor(hex: 0xE4E8F0),
            tabInactiveForeground: NSColor(hex: 0x757C8A),
            accent: NSColor(hex: 0x6EA8FE),
            muted: NSColor(hex: 0x6B7280),
            bidiMarker: NSColor(hex: 0xFFB4A2),
            bidiMarkerBackground: NSColor(hex: 0xC0392B, alpha: 0.32)
        )
        t.buildAttributes([
            .plain: NSColor(hex: 0xC8CCD4),
            .keyword: NSColor(hex: 0xC678DD),
            .type: NSColor(hex: 0xE5C07B),
            .constant: NSColor(hex: 0xD19A66),
            .string: NSColor(hex: 0x98C379),
            .escape: NSColor(hex: 0x56B6C2),
            .comment: NSColor(hex: 0x5C6370),
            .docComment: NSColor(hex: 0x7F8C98),
            .number: NSColor(hex: 0xD19A66),
            .function: NSColor(hex: 0x61AFEF),
            .property: NSColor(hex: 0xE06C75),
            .operatorToken: NSColor(hex: 0x56B6C2),
            .punctuation: NSColor(hex: 0x8B92A0),
            .attribute: NSColor(hex: 0xE5C07B),
            .preprocessor: NSColor(hex: 0xC678DD),
            .heading: NSColor(hex: 0x61AFEF),
            .emphasis: NSColor(hex: 0xC8CCD4),
            .strong: NSColor(hex: 0xE5C07B),
            .link: NSColor(hex: 0x56B6C2),
            .codeSpan: NSColor(hex: 0x98C379),
            .bidiControl: NSColor(hex: 0xFFB4A2),
            .invisible: NSColor(hex: 0x4B515D)
        ], oblique: [.comment, .docComment, .emphasis],
           bold: [.heading, .strong],
           underline: [.link])
        return t
    }()

    static let light: Theme = {
        var t = Theme(
            name: "Paper",
            isDark: false,
            background: NSColor(hex: 0xFBFBFA),
            foreground: NSColor(hex: 0x2E3138),
            caret: NSColor(hex: 0x2965C8),
            selection: NSColor(hex: 0xCADEFB),
            gutterForeground: NSColor(hex: 0xB4B8BE),
            gutterActiveForeground: NSColor(hex: 0x585D66),
            chrome: NSColor(hex: 0xEFEFED),
            chromeBorder: NSColor(hex: 0x000000, alpha: 0.12),
            tabActiveBackground: NSColor(hex: 0xFBFBFA),
            tabActiveForeground: NSColor(hex: 0x1F2228),
            tabInactiveForeground: NSColor(hex: 0x7B8089),
            accent: NSColor(hex: 0x2965C8),
            muted: NSColor(hex: 0x8A8F98),
            bidiMarker: NSColor(hex: 0x8C2F22),
            bidiMarkerBackground: NSColor(hex: 0xE74C3C, alpha: 0.22)
        )
        t.buildAttributes([
            .plain: NSColor(hex: 0x2E3138),
            .keyword: NSColor(hex: 0xA626A4),
            .type: NSColor(hex: 0xB07A1B),
            .constant: NSColor(hex: 0x986801),
            .string: NSColor(hex: 0x40803F),
            .escape: NSColor(hex: 0x0184BC),
            .comment: NSColor(hex: 0x9FA6B0),
            .docComment: NSColor(hex: 0x8A93A0),
            .number: NSColor(hex: 0x986801),
            .function: NSColor(hex: 0x3D74C9),
            .property: NSColor(hex: 0xC1462F),
            .operatorToken: NSColor(hex: 0x0184BC),
            .punctuation: NSColor(hex: 0x6C727C),
            .attribute: NSColor(hex: 0xB07A1B),
            .preprocessor: NSColor(hex: 0xA626A4),
            .heading: NSColor(hex: 0x3D74C9),
            .emphasis: NSColor(hex: 0x2E3138),
            .strong: NSColor(hex: 0x986801),
            .link: NSColor(hex: 0x0184BC),
            .codeSpan: NSColor(hex: 0x40803F),
            .bidiControl: NSColor(hex: 0x8C2F22),
            .invisible: NSColor(hex: 0xB4B8BE)
        ], oblique: [.comment, .docComment, .emphasis],
           bold: [.heading, .strong],
           underline: [.link])
        return t
    }()
}
