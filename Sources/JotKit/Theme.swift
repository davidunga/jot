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

/// Ayu, by Ike Ku (https://github.com/ayu-theme). Both palettes are the
/// upstream ones; where Ayu specifies a colour with alpha — comments, the
/// gutter, the selection — it is flattened here against the editor background,
/// since these attributes are painted, not composited.
///
/// Ayu Light's hues are kept but darkened: as published, most of them have less
/// than 3:1 contrast on the background. All text here has at least 4.5:1, in
/// the light palette on selected text too. Dark needed it only for comments and
/// the quieter labels.
extension Theme {
    static let dark: Theme = {
        var t = Theme(
            name: "Ayu Dark",
            isDark: true,
            background: NSColor(hex: 0x0D1017),
            foreground: NSColor(hex: 0xBFBDB6),
            caret: NSColor(hex: 0xE6B450),
            selection: NSColor(hex: 0x1C3B5D),
            gutterForeground: NSColor(hex: 0x464B56),
            gutterActiveForeground: NSColor(hex: 0x6C7380),
            chrome: NSColor(hex: 0x0B0E14),
            chromeBorder: NSColor(hex: 0x3D424D),
            tabActiveBackground: NSColor(hex: 0x0D1017),
            tabActiveForeground: NSColor(hex: 0xBFBDB6),
            tabInactiveForeground: NSColor(hex: 0x757C8A),
            accent: NSColor(hex: 0xE6B450),
            muted: NSColor(hex: 0x757C8A),
            bidiMarker: NSColor(hex: 0xF26D78),
            bidiMarkerBackground: NSColor(hex: 0xD95757, alpha: 0.32)
        )
        t.buildAttributes([
            .plain: NSColor(hex: 0xBFBDB6),
            .keyword: NSColor(hex: 0xFF8F40),
            .type: NSColor(hex: 0x59C2FF),
            .constant: NSColor(hex: 0xD2A6FF),
            .string: NSColor(hex: 0xAAD94C),
            .escape: NSColor(hex: 0xE6B673),
            .comment: NSColor(hex: 0x747C86),
            .docComment: NSColor(hex: 0x868E98),
            .number: NSColor(hex: 0xD2A6FF),
            .function: NSColor(hex: 0xFFB454),
            .property: NSColor(hex: 0x39BAE6),
            .operatorToken: NSColor(hex: 0xF29668),
            .punctuation: NSColor(hex: 0x898886),
            .attribute: NSColor(hex: 0xE6B673),
            .preprocessor: NSColor(hex: 0xFF8F40),
            .heading: NSColor(hex: 0x59C2FF),
            .emphasis: NSColor(hex: 0xF07178),
            .strong: NSColor(hex: 0xF07178),
            .link: NSColor(hex: 0x39BAE6),
            .codeSpan: NSColor(hex: 0xAAD94C),
            .bidiControl: NSColor(hex: 0xF26D78),
            .invisible: NSColor(hex: 0x464B56)
        ], oblique: [.comment, .docComment, .emphasis],
           bold: [.heading, .strong],
           underline: [.link])
        return t
    }()

    static let light: Theme = {
        var t = Theme(
            name: "Ayu Light",
            isDark: false,
            background: NSColor(hex: 0xFCFCFC),
            foreground: NSColor(hex: 0x464B50),
            caret: NSColor(hex: 0xFFAA33),
            selection: NSColor(hex: 0xD7E4F6),
            gutterForeground: NSColor(hex: 0x8D939B),
            gutterActiveForeground: NSColor(hex: 0x6B727A),
            chrome: NSColor(hex: 0xF8F9FA),
            chromeBorder: NSColor(hex: 0x000000, alpha: 0.15),
            tabActiveBackground: NSColor(hex: 0xFCFCFC),
            tabActiveForeground: NSColor(hex: 0x464B50),
            tabInactiveForeground: NSColor(hex: 0x6B727A),
            accent: NSColor(hex: 0xFFAA33),
            muted: NSColor(hex: 0x6B727A),
            bidiMarker: NSColor(hex: 0xC02020),
            bidiMarkerBackground: NSColor(hex: 0xC02020, alpha: 0.20)
        )
        t.buildAttributes([
            .plain: NSColor(hex: 0x464B50),
            .keyword: NSColor(hex: 0xAB4600),
            .type: NSColor(hex: 0x1568A4),
            .constant: NSColor(hex: 0x8049B8),
            .string: NSColor(hex: 0x476F00),
            .escape: NSColor(hex: 0x7A5C2E),
            .comment: NSColor(hex: 0x5F6165),
            .docComment: NSColor(hex: 0x5A5D62),
            .number: NSColor(hex: 0x8049B8),
            .function: NSColor(hex: 0x7D5F00),
            .property: NSColor(hex: 0x1C6B86),
            .operatorToken: NSColor(hex: 0xA8481A),
            .punctuation: NSColor(hex: 0x5F6268),
            .attribute: NSColor(hex: 0x7A5C2E),
            .preprocessor: NSColor(hex: 0xAB4600),
            .heading: NSColor(hex: 0x1568A4),
            .emphasis: NSColor(hex: 0xC11F1F),
            .strong: NSColor(hex: 0xC11F1F),
            .link: NSColor(hex: 0x1C6B86),
            .codeSpan: NSColor(hex: 0x476F00),
            .bidiControl: NSColor(hex: 0xC02020),
            .invisible: NSColor(hex: 0x8D939B)
        ], oblique: [.comment, .docComment, .emphasis],
           bold: [.heading, .strong],
           underline: [.link])
        return t
    }()
}
