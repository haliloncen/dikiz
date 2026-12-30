import Foundation

/// Names with Turkish letters. The scanners read names as ASCII, so they get a copy in which a name
/// that may be a secret's is ASCII too: a Turkish letter (two bytes) becomes the plain letter and
/// `mark`, which counts as a part of the name. Offsets stay the same, and the masked text gets its
/// letters back. Everything else in the text is left alone.
struct TurkishNames {
    /// DEL. A text that has it already is not changed.
    static let mark: UInt8 = 0x7F

    let text: String

    /// nil when no name needs it.
    init?(_ original: String) {
        var original = original
        let folded = original.withUTF8 { b -> String? in
            guard let base = b.baseAddress, let first = b.firstIndex(where: { $0 >= 0xC3 && $0 <= 0xC5 }),
                  memchr(base, Int32(Self.mark), b.count) == nil else { return nil }
            let n = b.count
            var out: [UInt8] = []
            var i = first, done = 0
            while i + 1 < n {
                guard Self.plain(b[i], b[i + 1]) != nil else { i += 1; continue }
                var start = i, end = i
                while start > done {
                    if InlineSecrets.isNameByte(b[start - 1]) { start -= 1 } else { break }
                }
                var run = Array(b[start..<i])
                while end < n {
                    if InlineSecrets.isNameByte(b[end]) {
                        run.append(b[end])
                        end += 1
                    } else if end + 1 < n, let letter = Self.plain(b[end], b[end + 1]) {
                        run.append(letter)
                        run.append(Self.mark)
                        end += 2
                    } else { break }
                }
                if run.withUnsafeBufferPointer(SecretNames.mayBeSensitive) {
                    if out.isEmpty { out = Array(b) }
                    out.replaceSubrange(start..<end, with: run)
                }
                done = end
                i = end
            }
            return out.isEmpty ? nil : String(decoding: out, as: UTF8.self)
        }
        guard let folded else { return nil }
        text = folded
    }

    /// `masked` with the letters of the original.
    static func restored(_ masked: String) -> String {
        var masked = masked
        return masked.withUTF8 { b -> String in
            var out: [UInt8] = []
            out.reserveCapacity(b.count)
            for c in b {
                if c == mark, let plain = out.last, let pair = letter(plain) {
                    out[out.count - 1] = pair.0
                    out.append(pair.1)
                } else {
                    out.append(c)
                }
            }
            return String(decoding: out, as: UTF8.self)
        }
    }

    /// The ASCII letter for the code point of a Turkish one.
    static func plain(_ code: UInt32) -> UInt8? {
        code >= 0xC0 && code < 0x180 ? plain(UInt8(0xC0 | code >> 6), UInt8(0x80 | code & 0x3F)) : nil
    }

    /// The ASCII letter for the two bytes of a Turkish one.
    static func plain(_ a: UInt8, _ b: UInt8) -> UInt8? {
        switch (a, b) {
        case (0xC5, 0x9F): UInt8(ascii: "s")
        case (0xC5, 0x9E): UInt8(ascii: "S")
        case (0xC4, 0xB1): UInt8(ascii: "i")
        case (0xC4, 0xB0): UInt8(ascii: "I")
        case (0xC4, 0x9F): UInt8(ascii: "g")
        case (0xC4, 0x9E): UInt8(ascii: "G")
        case (0xC3, 0xA7): UInt8(ascii: "c")
        case (0xC3, 0x87): UInt8(ascii: "C")
        case (0xC3, 0xB6): UInt8(ascii: "o")
        case (0xC3, 0x96): UInt8(ascii: "O")
        case (0xC3, 0xBC): UInt8(ascii: "u")
        case (0xC3, 0x9C): UInt8(ascii: "U")
        default: nil
        }
    }

    private static func letter(_ plain: UInt8) -> (UInt8, UInt8)? {
        switch plain {
        case UInt8(ascii: "s"): (0xC5, 0x9F)
        case UInt8(ascii: "S"): (0xC5, 0x9E)
        case UInt8(ascii: "i"): (0xC4, 0xB1)
        case UInt8(ascii: "I"): (0xC4, 0xB0)
        case UInt8(ascii: "g"): (0xC4, 0x9F)
        case UInt8(ascii: "G"): (0xC4, 0x9E)
        case UInt8(ascii: "c"): (0xC3, 0xA7)
        case UInt8(ascii: "C"): (0xC3, 0x87)
        case UInt8(ascii: "o"): (0xC3, 0xB6)
        case UInt8(ascii: "O"): (0xC3, 0x96)
        case UInt8(ascii: "u"): (0xC3, 0xBC)
        case UInt8(ascii: "U"): (0xC3, 0x9C)
        default: nil
        }
    }
}
