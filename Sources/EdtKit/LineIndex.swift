import Foundation

/// UTF-16 offsets of every line start. Kept incrementally so that a keystroke
/// in a 200k-line file costs an integer shift over the tail rather than a
/// rescan of the document.
final class LineIndex {

    private(set) var starts: [Int] = [0]

    var lineCount: Int { starts.count }

    func rebuild(_ text: NSString) {
        let length = text.length
        var result: [Int] = [0]
        result.reserveCapacity(max(16, length / 30))

        let chunkSize = 8192
        var buffer = [unichar](repeating: 0, count: min(chunkSize, max(length, 1)))
        var i = 0
        while i < length {
            let n = min(chunkSize, length - i)
            text.getCharacters(&buffer, range: NSRange(location: i, length: n))
            for k in 0..<n where buffer[k] == 0x0A {
                result.append(i + k + 1)
            }
            i += n
        }
        starts = result
    }

    /// Splice in the lines touched by an edit and shift everything after it.
    /// `editedRange` is expressed in the *new* text; `delta` is the length change.
    /// Returns the index of the first line whose content may have changed.
    @discardableResult
    func update(_ text: NSString, editedRange: NSRange, delta: Int) -> Int {
        let newLength = text.length
        let oldLength = newLength - delta
        guard oldLength >= 0, !starts.isEmpty else {
            rebuild(text)
            return 0
        }

        let editStart = min(max(editedRange.location, 0), newLength)
        let newEnd = min(NSMaxRange(editedRange), newLength)
        let oldEnd = min(max(newEnd - delta, editStart), oldLength)

        let firstLine = lineNumber(at: editStart)
        let lastOldLine = lineNumber(at: oldEnd)
        let tailIndex = lastOldLine + 1

        let scanStart = starts[firstLine]
        let atEOF = tailIndex >= starts.count
        let scanEnd = atEOF ? newLength : min(starts[tailIndex] + delta, newLength)

        var inserted: [Int] = []
        if scanStart < scanEnd {
            let span = scanEnd - scanStart
            var buffer = [unichar](repeating: 0, count: span)
            text.getCharacters(&buffer, range: NSRange(location: scanStart, length: span))
            for k in 0..<span where buffer[k] == 0x0A {
                let lineStart = scanStart + k + 1
                // A newline landing exactly on `scanEnd` already has its line
                // start recorded in the (shifted) tail, unless we ran to EOF.
                if lineStart < scanEnd || atEOF {
                    inserted.append(lineStart)
                }
            }
        }

        var next: [Int] = []
        next.reserveCapacity(starts.count + inserted.count)
        next.append(contentsOf: starts[0...firstLine])
        next.append(contentsOf: inserted)
        if !atEOF {
            for k in tailIndex..<starts.count {
                next.append(starts[k] + delta)
            }
        }
        starts = next
        return firstLine
    }

    /// Index of the line containing `offset` (largest `i` with `starts[i] <= offset`).
    func lineNumber(at offset: Int) -> Int {
        if offset <= 0 { return 0 }
        var low = 0
        var high = starts.count - 1
        if offset >= starts[high] { return high }
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return low
    }

    /// Full range of a line, including its trailing newline.
    func lineRange(_ line: Int, totalLength: Int) -> NSRange {
        guard line >= 0, line < starts.count else { return NSRange(location: totalLength, length: 0) }
        let start = starts[line]
        let end = line + 1 < starts.count ? starts[line + 1] : totalLength
        return NSRange(location: start, length: max(0, end - start))
    }

    /// Range of a line's content, excluding the trailing newline.
    func contentRange(_ line: Int, totalLength: Int) -> NSRange {
        var range = lineRange(line, totalLength: totalLength)
        if range.length > 0, line + 1 < starts.count {
            range.length -= 1
        }
        return range
    }
}
