import Foundation

enum TextDirection {
    case ltr
    case rtl
    case neutral
}

/// How a buffer decides its writing direction.
enum DirectionMode: Int {
    /// Resolve per paragraph from its first strong character (the Unicode
    /// Bidirectional Algorithm's P2/P3 rules). This is the correct default:
    /// a line of code stays LTR, a Hebrew comment line lays out RTL.
    case auto = 0
    /// Force the whole document left-to-right.
    case forceLTR = 1
    /// Force the whole document right-to-left.
    case forceRTL = 2

    var label: String {
        switch self {
        case .auto: return "Auto"
        case .forceLTR: return "LTR"
        case .forceRTL: return "RTL"
        }
    }
}

enum BiDi {

    // MARK: - Strong character classification

    /// Scalars with a strong right-to-left bidi class (R or AL).
    @inline(__always)
    static func isStrongRTL(_ v: UInt32) -> Bool {
        switch v {
        case 0x0590...0x05FF:               // Hebrew
            return true
        case 0x0600...0x06FF:               // Arabic
            // Arabic-Indic digits and numeric separators are AN/ET, not strong.
            if (0x0660...0x0669).contains(v) { return false }
            if (0x06F0...0x06F9).contains(v) { return false }
            if v == 0x066B || v == 0x066C { return false }
            if v == 0x0600 || v == 0x0601 || v == 0x0602 || v == 0x0603 { return false }
            if v == 0x061C { return false }  // ALM is a control, not strong
            return true
        case 0x0700...0x074F:               // Syriac
            return true
        case 0x0750...0x077F:               // Arabic Supplement
            return true
        case 0x0780...0x07BF:               // Thaana
            return true
        case 0x07C0...0x07FF:               // NKo
            return true
        case 0x0800...0x083F:               // Samaritan
            return true
        case 0x0840...0x085F:               // Mandaic
            return true
        case 0x0860...0x08FF:               // Syriac Sup. / Arabic Extended A-B
            return true
        case 0xFB1D...0xFB4F:               // Hebrew presentation forms
            return true
        case 0xFB50...0xFDFF:               // Arabic presentation forms A
            return true
        case 0xFE70...0xFEFF:               // Arabic presentation forms B
            return true
        case 0x10800...0x10FFF:             // Cypriot, Phoenician, Kharoshthi, ...
            return true
        case 0x1E800...0x1EFFF:             // Mende Kikakui, Adlam, Arabic Math
            return true
        default:
            return false
        }
    }

    /// Scalars with a strong left-to-right bidi class (L). Deliberately an
    /// approximation — it only has to be right about the *first* strong
    /// character, and everything not covered here falls through as neutral.
    @inline(__always)
    static func isStrongLTR(_ v: UInt32) -> Bool {
        switch v {
        case 0x41...0x5A, 0x61...0x7A:      // ASCII letters
            return true
        case 0x00C0...0x02AF:               // Latin supplement / extended
            return true
        case 0x0370...0x03FF, 0x0400...0x052F:  // Greek, Cyrillic
            return true
        case 0x0900...0x109F:               // Indic + SE Asian scripts
            return true
        case 0x10A0...0x10FF, 0x1100...0x11FF:  // Georgian, Hangul Jamo
            return true
        case 0x1E00...0x1FFF:               // Latin/Greek extended additional
            return true
        case 0x2C00...0x2DFF, 0x2E80...0xA4CF:  // Glagolitic ... Yi
            return true
        case 0xAC00...0xD7AF:               // Hangul syllables
            return true
        case 0xF900...0xFAFF:               // CJK compatibility ideographs
            return true
        case 0x1F00...0x1FFF:
            return true
        case 0x20000...0x2FA1F:             // CJK extension planes
            return true
        default:
            return false
        }
    }

    /// The Unicode explicit bidirectional formatting characters. These are
    /// zero-width and invisible, which makes them a notorious source of
    /// confusion (and of "trojan source" style bugs) — the editor renders
    /// them with a visible marker.
    @inline(__always)
    static func isControl(_ v: UInt32) -> Bool {
        switch v {
        case 0x200E, 0x200F, 0x061C:                 // LRM, RLM, ALM
            return true
        case 0x202A, 0x202B, 0x202C, 0x202D, 0x202E: // LRE, RLE, PDF, LRO, RLO
            return true
        case 0x2066, 0x2067, 0x2068, 0x2069:         // LRI, RLI, FSI, PDI
            return true
        default:
            return false
        }
    }

    static func controlName(_ v: UInt32) -> String? {
        switch v {
        case 0x200E: return "LRM — left-to-right mark"
        case 0x200F: return "RLM — right-to-left mark"
        case 0x061C: return "ALM — Arabic letter mark"
        case 0x202A: return "LRE — left-to-right embedding"
        case 0x202B: return "RLE — right-to-left embedding"
        case 0x202C: return "PDF — pop directional formatting"
        case 0x202D: return "LRO — left-to-right override"
        case 0x202E: return "RLO — right-to-left override"
        case 0x2066: return "LRI — left-to-right isolate"
        case 0x2067: return "RLI — right-to-left isolate"
        case 0x2068: return "FSI — first strong isolate"
        case 0x2069: return "PDI — pop directional isolate"
        default: return nil
        }
    }

    // MARK: - Direction resolution

    /// Rule P2/P3: scan for the first strong character, ignoring anything
    /// inside an isolate. Returns `.neutral` when the text has no strong
    /// character at all (pure punctuation, digits, or empty).
    static func firstStrongDirection(in text: NSString, range: NSRange) -> TextDirection {
        let end = min(NSMaxRange(range), text.length)
        var i = range.location
        var isolateDepth = 0

        var buffer = [unichar](repeating: 0, count: 0)
        let chunkSize = 512
        while i < end {
            let chunkLength = min(chunkSize, end - i)
            buffer = [unichar](repeating: 0, count: chunkLength)
            text.getCharacters(&buffer, range: NSRange(location: i, length: chunkLength))

            var k = 0
            while k < chunkLength {
                let unit = UInt32(buffer[k])
                var scalar = unit
                var width = 1

                // Combine a surrogate pair when it is fully inside the chunk.
                if unit >= 0xD800 && unit <= 0xDBFF && k + 1 < chunkLength {
                    let low = UInt32(buffer[k + 1])
                    if low >= 0xDC00 && low <= 0xDFFF {
                        scalar = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
                        width = 2
                    }
                }

                switch scalar {
                case 0x2066, 0x2067, 0x2068:
                    isolateDepth += 1
                case 0x2069:
                    if isolateDepth > 0 { isolateDepth -= 1 }
                default:
                    if isolateDepth == 0 {
                        if isStrongRTL(scalar) { return .rtl }
                        if isStrongLTR(scalar) { return .ltr }
                    }
                }
                k += width
            }
            i += chunkLength
        }
        return .neutral
    }

    /// Direction for the document as a whole, used when the user asks for a
    /// single base direction rather than per-paragraph resolution.
    static func documentDirection(in text: NSString) -> TextDirection {
        // Only the head of the file matters, and scanning all of a 50 MB file
        // to pick a default would be silly.
        let probe = NSRange(location: 0, length: min(text.length, 64 * 1024))
        return firstStrongDirection(in: text, range: probe)
    }

    /// True when the text contains any RTL-script character. Used to decide
    /// whether to bother with the per-paragraph direction pass at all.
    static func containsRTL(in text: NSString, range: NSRange) -> Bool {
        let end = min(NSMaxRange(range), text.length)
        var i = range.location
        let chunkSize = 1024
        while i < end {
            let chunkLength = min(chunkSize, end - i)
            var buffer = [unichar](repeating: 0, count: chunkLength)
            text.getCharacters(&buffer, range: NSRange(location: i, length: chunkLength))
            for unit in buffer where unit >= 0x0590 {
                if isStrongRTL(UInt32(unit)) { return true }
            }
            i += chunkLength
        }
        return false
    }
}
