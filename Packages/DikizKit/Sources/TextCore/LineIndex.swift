import Foundation

/// UTF-16 start offsets of every line of a text (LF, CRLF and CR all end a line).
/// Built once per document; lookups are binary searches. Used for line numbers and for
/// colouring line ranges lazily.
public struct LineIndex: Sendable {
    /// `starts[i]` = UTF-16 offset where line `i` begins. Always has at least one element (0).
    public let starts: [Int]
    /// UTF-16 length of the whole text.
    public let length: Int
    /// Longest line in UTF-16 units (without its terminator).
    public let longestLine: Int

    public init(_ text: NSString) {
        let n = text.length
        var starts: [Int] = [0]
        starts.reserveCapacity(max(16, n / 32))
        var longest = 0
        var lineStart = 0
        let chunk = 64 * 1024
        let buffer = UnsafeMutablePointer<unichar>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        var offset = 0
        var pendingCR = false
        while offset < n {
            let count = min(chunk, n - offset)
            text.getCharacters(buffer, range: NSRange(location: offset, length: count))
            var p = buffer
            let stop = buffer + count
            while p < stop {
                let c = p.pointee
                // Only LF, CR and the byte after a CR matter; everything else is skipped quickly.
                if c > 13 && !pendingCR { p += 1; continue }
                let pos = offset + (p - buffer)
                if pendingCR {
                    pendingCR = false
                    if c == 10 { // CRLF: the line already ended at the CR; move the start past LF.
                        starts[starts.count - 1] = pos + 1
                        lineStart = pos + 1
                        p += 1
                        continue
                    }
                }
                if c == 10 || c == 13 {
                    longest = max(longest, pos - lineStart)
                    lineStart = pos + 1
                    starts.append(pos + 1)
                    if c == 13 { pendingCR = true } else { p += 1 + Self.wideIndent(p + 1, stop); continue }
                }
                p += 1
            }
            offset += count
        }
        longest = max(longest, n - lineStart)
        // A final line terminator does not open a new (empty) line.
        if starts.count > 1, starts[starts.count - 1] == n { starts.removeLast() }
        self.starts = starts
        self.length = n
        self.longestLine = longest
    }

    public init(_ text: String) { self.init(text as NSString) }

    public var count: Int { starts.count }

    /// Line containing UTF-16 `offset` (0-based).
    public func line(containing offset: Int) -> Int {
        var lo = 0, hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// UTF-16 range of line `i` including its terminator.
    public func rangeWithTerminator(of i: Int) -> NSRange {
        let start = starts[i]
        let end = i + 1 < starts.count ? starts[i + 1] : length
        return NSRange(location: start, length: end - start)
    }

    /// UTF-16 range of line `i` without its terminator.
    public func contentRange(of i: Int, in text: NSString) -> NSRange {
        var r = rangeWithTerminator(of: i)
        while r.length > 0 {
            let c = text.character(at: r.location + r.length - 1)
            if c == 10 || c == 13 { r.length -= 1 } else { break }
        }
        return r
    }

    private static let blanks = [unichar](repeating: 32, count: 16)

    /// Spaces at `p` in whole groups of 16, found without looking at each: the deep indentation of a
    /// broken-up minified file is most of its text.
    private static func wideIndent(_ p: UnsafePointer<unichar>, _ stop: UnsafePointer<unichar>) -> Int {
        guard stop - p >= 16, p.pointee == 32 else { return 0 }
        return blanks.withUnsafeBufferPointer { blanks in
            var n = 0
            while stop - p - n >= 16, memcmp(p + n, blanks.baseAddress!, 32) == 0 { n += 16 }
            return n
        }
    }

    /// Widest line in display columns: tabs advance to the next multiple of `tabWidth`, wide
    /// East Asian characters and emoji count as two. Used to size a non-wrapping text view
    /// without laying out the whole document.
    public static func maxColumns(_ text: NSString, tabWidth: Int = 4) -> Int {
        let n = text.length
        let chunk = 64 * 1024
        let buffer = UnsafeMutablePointer<unichar>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        var offset = 0, column = 0, widest = 0
        while offset < n {
            let count = min(chunk, n - offset)
            text.getCharacters(buffer, range: NSRange(location: offset, length: count))
            var p = buffer
            let stop = buffer + count
            while p < stop {
                if column == 0 {
                    column = wideIndent(p, stop)
                    p += column
                    if p == stop { break }
                }
                let c = p.pointee
                p += 1
                if c > 13 && c < 0x1100 { column += 1; continue }
                if c < 0x1100 {
                    if c == 10 || c == 13 {
                        if column > widest { widest = column }
                        column = 0
                    } else if c == 9 {
                        column += tabWidth - column % tabWidth
                    } else {
                        column += 1
                    }
                } else if (c >= 0x2E80 && c <= 0xA4CF) || (c >= 0xAC00 && c <= 0xD7A3) || (c >= 0xF900 && c <= 0xFAFF)
                            || (c >= 0xFE30 && c <= 0xFE6F) || (c >= 0xFF00 && c <= 0xFF60) || (c <= 0x115F) {
                    column += 2
                } else if c >= 0xD800 && c <= 0xDBFF {
                    column += 2 // high surrogate: emoji or rare CJK
                } else if c >= 0xDC00 && c <= 0xDFFF {
                    continue // low surrogate, counted with the high one
                } else {
                    column += 1
                }
            }
            offset += count
        }
        return max(widest, column)
    }
}
