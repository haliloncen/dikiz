import Foundation

/// Line breaks of a text. A file ends its lines with LF, CRLF or CR, and Swift reads CRLF as one
/// `Character`, so `split(separator: "\n")` sees one long line there. The masks work on lines:
/// they get a copy whose lines all end with LF, and the masked text gets the breaks of the file
/// back (line numbers and the line-ending label of a viewer stay those of the file).
struct LineBreaks {
    enum Break: UInt8 { case lf, crlf, cr }

    /// The text with LF line breaks.
    let text: String
    /// What ended each line of the original, in order.
    let breaks: [Break]

    /// nil when the text has no CR: it can be masked as it is.
    init?(_ original: String) {
        var original = original
        let parts = original.withUTF8 { bytes -> (String, [Break])? in
            guard let b = bytes.baseAddress, memchr(b, 13, bytes.count) != nil else { return nil }
            let n = bytes.count
            var out: [UInt8] = []
            var breaks: [Break] = []
            out.reserveCapacity(n)
            var i = 0
            // The next LF and the next CR; each is looked up again only once it is passed.
            var lf = Self.next(10, b, 0, n), cr = Self.next(13, b, 0, n)
            while i < n {
                let at = min(lf, cr)
                out.append(contentsOf: UnsafeBufferPointer(start: b + i, count: at - i))
                guard at < n else { break }
                out.append(10)
                if cr < lf {
                    let pair = lf < n && cr + 1 == lf
                    breaks.append(pair ? .crlf : .cr)
                    i = pair ? lf + 1 : cr + 1
                } else {
                    breaks.append(.lf)
                    i = lf + 1
                }
                if lf < i { lf = Self.next(10, b, i, n) }
                if cr < i { cr = Self.next(13, b, i, n) }
            }
            return (String(decoding: out, as: UTF8.self), breaks)
        }
        guard let parts else { return nil }
        (text, breaks) = parts
    }

    /// `masked` with the breaks of the original. A mask that dropped lines (an env thumbnail shows
    /// its assignments only) gets the break of the first line everywhere.
    func restored(_ masked: String) -> String {
        var masked = masked
        return masked.withUTF8 { bytes -> String in
            guard let b = bytes.baseAddress, let first = breaks.first else { return String(decoding: bytes, as: UTF8.self) }
            let n = bytes.count
            var count = 0, i = 0
            while i < n {
                let at = Self.next(10, b, i, n)
                if at < n { count += 1 }
                i = at + 1
            }
            let sameLines = count == breaks.count
            var out: [UInt8] = []
            out.reserveCapacity(n + count)
            var line = 0
            i = 0
            while i < n {
                let at = Self.next(10, b, i, n)
                out.append(contentsOf: UnsafeBufferPointer(start: b + i, count: at - i))
                guard at < n else { break }
                switch sameLines ? breaks[line] : first {
                case .lf: out.append(10)
                case .crlf: out.append(13); out.append(10)
                case .cr: out.append(13)
                }
                line += 1
                i = at + 1
            }
            return String(decoding: out, as: UTF8.self)
        }
    }

    private static func next(_ c: Int32, _ b: UnsafePointer<UInt8>, _ from: Int, _ n: Int) -> Int {
        guard from < n, let hit = memchr(b + from, c, n - from) else { return n }
        return UnsafeRawPointer(hit) - UnsafeRawPointer(b)
    }
}
