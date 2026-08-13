import Foundation

func lineIndexTests() {
    suite("LineIndex") {

        test("rebuild counts lines") {
            let index = LineIndex()

            index.rebuild("")
            expectEqual(index.starts, [0])

            index.rebuild("one")
            expectEqual(index.starts, [0])

            index.rebuild("one\ntwo")
            expectEqual(index.starts, [0, 4])

            // A trailing newline creates a real (empty) final line.
            index.rebuild("one\ntwo\n")
            expectEqual(index.starts, [0, 4, 8])
            expectEqual(index.lineCount, 3)
        }

        test("line number lookup") {
            let index = LineIndex()
            index.rebuild("abc\nde\n\nfghi")
            expectEqual(index.starts, [0, 4, 7, 8])

            expectEqual(index.lineNumber(at: 0), 0)
            expectEqual(index.lineNumber(at: 3), 0)
            expectEqual(index.lineNumber(at: 4), 1)
            expectEqual(index.lineNumber(at: 6), 1)
            expectEqual(index.lineNumber(at: 7), 2)
            expectEqual(index.lineNumber(at: 8), 3)
            expectEqual(index.lineNumber(at: 12), 3)
            expectEqual(index.lineNumber(at: 9_999), 3)
        }

        test("content range excludes the newline") {
            let text = "abc\nde\n" as NSString
            let index = LineIndex()
            index.rebuild(text)
            expectEqual(index.contentRange(0, totalLength: text.length), NSRange(location: 0, length: 3))
            expectEqual(index.contentRange(1, totalLength: text.length), NSRange(location: 4, length: 2))
            expectEqual(index.contentRange(2, totalLength: text.length), NSRange(location: 7, length: 0))
        }

        // The incremental splice runs on every keystroke and is the easiest
        // thing here to get subtly wrong, so fuzz it against a full rebuild.
        test("incremental update matches a full rebuild (3000 random edits)") {
            var rng = SplitMix64(seed: 0x5EED_1234)
            let alphabet = Array("ab\n\n cd\nxyz\n")
            let text = NSMutableString(string: "first line\nsecond\n\nfourth line here\n")

            let incremental = LineIndex()
            incremental.rebuild(text)

            for iteration in 0..<3_000 {
                let location = Int(rng.next() % UInt64(text.length + 1))
                let deletableLimit = min(text.length - location, 9)
                let deleteLength = deletableLimit > 0 ? Int(rng.next() % UInt64(deletableLimit + 1)) : 0

                var insertion = ""
                for _ in 0..<Int(rng.next() % 7) {
                    insertion.append(alphabet[Int(rng.next() % UInt64(alphabet.count))])
                }

                let inserted = (insertion as NSString).length
                text.replaceCharacters(in: NSRange(location: location, length: deleteLength),
                                       with: insertion)
                incremental.update(text,
                                   editedRange: NSRange(location: location, length: inserted),
                                   delta: inserted - deleteLength)

                let reference = LineIndex()
                reference.rebuild(text)
                if incremental.starts != reference.starts {
                    expectEqual(incremental.starts, reference.starts,
                                "diverged at iteration \(iteration) replacing "
                                + "{\(location), \(deleteLength)} with \(insertion.debugDescription)")
                    return
                }
            }
        }

        test("update handles whole-document replacement") {
            let text = NSMutableString(string: "a\nb\nc\n")
            let index = LineIndex()
            index.rebuild(text)

            let replacement = "x\ny\nz\nw"
            let old = text.length
            text.setString(replacement)
            index.update(text,
                         editedRange: NSRange(location: 0, length: (replacement as NSString).length),
                         delta: (replacement as NSString).length - old)

            let reference = LineIndex()
            reference.rebuild(text)
            expectEqual(index.starts, reference.starts)
        }

        test("update handles deletion to empty") {
            let text = NSMutableString(string: "alpha\nbeta\ngamma")
            let index = LineIndex()
            index.rebuild(text)

            let old = text.length
            text.setString("")
            index.update(text, editedRange: NSRange(location: 0, length: 0), delta: -old)
            expectEqual(index.starts, [0])
        }

        test("update handles multi-line paste and multi-line delete") {
            let text = NSMutableString(string: "one\ntwo\nthree\n")
            let index = LineIndex()
            index.rebuild(text)

            let paste = "A\nB\nC"
            text.replaceCharacters(in: NSRange(location: 4, length: 0), with: paste)
            index.update(text,
                         editedRange: NSRange(location: 4, length: (paste as NSString).length),
                         delta: (paste as NSString).length)
            var reference = LineIndex()
            reference.rebuild(text)
            expectEqual(index.starts, reference.starts, "after multi-line paste")

            text.replaceCharacters(in: NSRange(location: 2, length: 8), with: "")
            index.update(text, editedRange: NSRange(location: 2, length: 0), delta: -8)
            reference = LineIndex()
            reference.rebuild(text)
            expectEqual(index.starts, reference.starts, "after multi-line delete")
        }
    }
}
