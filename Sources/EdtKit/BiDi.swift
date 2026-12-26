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

    // LRM, RLM and ALM have strong classes in the standard, and are passed over
    // here all the same: an invisible character should not decide which way a
    // line runs. They still do their work on the text around them, and a
    // paragraph can be given a direction outright from the Text menu.

    /// Scalars with bidi class R or AL.
    static func isStrongRTL(_ v: UInt32) -> Bool {
        // No script between Samaritan's block and the presentation forms is RTL.
        guard v >= 0x0590, !(0x0900..<0xFB1D).contains(v), !isControl(v) else { return false }
        return contains(v, in: BidiClasses.rightToLeft)
    }

    /// Scalars with bidi class L.
    static func isStrongLTR(_ v: UInt32) -> Bool {
        if v < 0x80 { return (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) }
        return !isControl(v) && contains(v, in: BidiClasses.leftToRight)
    }

    /// Binary search over first/last pairs.
    private static func contains(_ v: UInt32, in ranges: [UInt32]) -> Bool {
        var (low, high) = (0, ranges.count / 2)
        while low < high {
            let middle = (low + high) / 2
            if v > ranges[middle * 2 + 1] { low = middle + 1 } else { high = middle }
        }
        return low * 2 < ranges.count && v >= ranges[low * 2]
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

    /// What to call an invisible character: a bidi control, or one of the
    /// spaces and joiners that are marked alongside them.
    static func invisibleName(_ v: UInt32) -> String? {
        switch v {
        case 0x00A0: return "NBSP — no-break space"
        case 0x200B: return "ZWSP — zero-width space"
        case 0x200C: return "ZWNJ — zero-width non-joiner"
        case 0x200D: return "ZWJ — zero-width joiner"
        case 0xFEFF: return "BOM — zero-width no-break space"
        default: return controlName(v)
        }
    }

    /// Rule P2/P3: scan for the first strong character, ignoring anything
    /// inside an isolate — up to its PDI or, failing one, the paragraph's end. Returns `.neutral` when the text has no strong
    /// character at all (pure punctuation, digits, or empty).
    static func firstStrongDirection(in text: NSString, range: NSRange) -> TextDirection {
        let end = min(NSMaxRange(range), text.length)
        var i = range.location
        var isolateDepth = 0

        var buffer = [unichar](repeating: 0, count: 0)
        let chunkSize = 512
        while i < end {
            var chunkLength = min(chunkSize, end - i)
            // A surrogate pair on the seam waits for the next chunk.
            if chunkLength > 1, i + chunkLength < end,
               UTF16.isLeadSurrogate(text.character(at: i + chunkLength - 1)) {
                chunkLength -= 1
            }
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
                case 0x0A, 0x0D, 0x1C...0x1E, 0x85, 0x2029:
                    isolateDepth = 0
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
                // Outside the BMP, the RTL scripts fill these leads' blocks.
                if isStrongRTL(UInt32(unit)) || unit == 0xD802 || unit == 0xD803
                    || unit == 0xD83A || unit == 0xD83B { return true }
            }
            i += chunkLength
        }
        return false
    }
}
