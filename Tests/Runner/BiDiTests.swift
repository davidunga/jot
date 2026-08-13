import Foundation

private func direction(_ text: String) -> TextDirection {
    let ns = text as NSString
    return BiDi.firstStrongDirection(in: ns, range: NSRange(location: 0, length: ns.length))
}

func bidiTests() {
    suite("BiDi") {

        test("strong direction detection across scripts") {
            expectEqual(direction("hello"), .ltr)
            expectEqual(direction("שלום"), .rtl)
            expectEqual(direction("مرحبا"), .rtl)
            expectEqual(direction("ܫܠܡܐ"), .rtl)      // Syriac
            expectEqual(direction("ދިވެހި"), .rtl)      // Thaana
            expectEqual(direction("Привет"), .ltr)     // Cyrillic
        }

        test("neutrals are skipped (rule P2)") {
            expectEqual(direction("   ...123 שלום"), .rtl)
            expectEqual(direction("// comment"), .ltr)
            expectEqual(direction("   -- 42 (!) "), .neutral)
            expectEqual(direction(""), .neutral)
        }

        test("arabic-indic digits are numbers, not strong letters") {
            expectEqual(direction("١٢٣ hello"), .ltr)
            expectEqual(direction("١٢٣ مرحبا"), .rtl)
        }

        test("isolate runs are skipped") {
            expectEqual(direction("\u{2066}hello\u{2069}שלום"), .rtl)
            expectEqual(direction("\u{2067}שלום\u{2069}hello"), .ltr)
        }

        test("bidi controls are not strong characters") {
            expectEqual(direction("\u{200E}\u{200F}\u{061C}"), .neutral)
            expectEqual(direction("\u{200F}hello"), .ltr)
        }

        test("control identification and naming") {
            for scalar: UInt32 in [0x200E, 0x200F, 0x061C, 0x202A, 0x202B,
                                   0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069] {
                expectTrue(BiDi.isControl(scalar), "U+\(String(scalar, radix: 16, uppercase: true))")
                expectNotNil(BiDi.controlName(scalar))
            }
            expectFalse(BiDi.isControl(0x0041))
            expectFalse(BiDi.isControl(0x05D0))
            expectFalse(BiDi.isControl(0x200B), "ZWSP is invisible but not a bidi control")
        }

        test("containsRTL scans past the first chunk") {
            let plain = "just ascii\nand more" as NSString
            expectFalse(BiDi.containsRTL(in: plain, range: NSRange(location: 0, length: plain.length)))

            let late = (String(repeating: "x", count: 5_000) + "שלום") as NSString
            expectTrue(BiDi.containsRTL(in: late, range: NSRange(location: 0, length: late.length)))
        }

        test("document direction uses the first strong character") {
            expectEqual(BiDi.documentDirection(in: "# כותרת\nbody" as NSString), .rtl)
            expectEqual(BiDi.documentDirection(in: "import Foundation\n// שלום" as NSString), .ltr)
        }

        test("surrogate pairs do not desynchronize the scan") {
            expectEqual(direction("\u{1E900}"), .rtl, "Adlam is RTL and outside the BMP")
            expectEqual(direction("\u{1F600} שלום"), .rtl, "emoji is not strong")
        }

        test("direction resolution is chunk-boundary safe") {
            // Push the first strong character across the 512-unit chunk seam.
            for padding in 508...516 {
                let source = String(repeating: " ", count: padding) + "שלום"
                expectEqual(direction(source), .rtl, "padding \(padding)")
            }
        }
    }
}
