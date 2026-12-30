import Foundation

/// Names with Turkish letters. The scanners read names as ASCII, so they get a copy in which a name
/// that may be a secret's is ASCII too: a Turkish letter (two bytes) becomes the plain letter and
/// `mark`, which counts as a part of the name. Offsets stay the same, and the masked text gets its
/// letters back. Everything else in the text is left alone.
struct TurkishNames {
    /// DEL. A text that has it already is not changed.
    static let mark: UInt8 = 0x7F

    let text: String

    /// `SecretNames.triggerSyllables` in either case. The last letter may be a Turkish one (`seç` is read
    /// as `sec`); one before it cannot, as its second byte stands between the letters.
    private static let syllables = NeedleSet(SecretNames.triggerSyllables.flatMap { syllable -> [String] in
        let letters = syllable.map { [String($0), $0.uppercased()] }
        // l10n-scan: off (letters, no text)
        let turkish = ["s": ["ş", "Ş"], "i": ["ı", "İ"], "g": ["ğ", "Ğ"], "c": ["ç", "Ç"], "o": ["ö", "Ö"], "u": ["ü", "Ü"]]
        // l10n-scan: on
        let last = letters[2] + (turkish[letters[2][0]] ?? [])
        return letters[0].flatMap { a in letters[1].flatMap { b in last.map { a + b + $0 } } }
    })

    /// nil when no name needs it.
    init?(_ original: String) {
        var original = original
        let folded = original.withUTF8 { b -> String? in
            // Every text that is shown passes here, and most names in a Turkish one are no secret's: only a
            // name with one of the syllables is looked at.
            let n = b.count
            guard let base = b.baseAddress, [0xC3, 0xC4, 0xC5].contains(where: { memchr(base, $0, n) != nil }),
                  memchr(base, Int32(Self.mark), n) == nil else { return nil }
            var hits: [Int] = []
            Self.syllables.forEach(in: base, count: n) { _, at in hits.append(at); return true }
            hits.sort()
            var out: [UInt8] = []
            var done = 0
            for hit in hits where hit >= done {
                var start = hit, end = hit
                var isTurkish = false
                while start > done {
                    if InlineSecrets.isNameByte(b[start - 1]) { start -= 1 }
                    else if start - 2 >= done, Self.plain(b[start - 2], b[start - 1]) != nil { start -= 2; isTurkish = true }
                    else { break }
                }
                while end < n {
                    if InlineSecrets.isNameByte(b[end]) { end += 1 }
                    else if end + 1 < n, Self.plain(b[end], b[end + 1]) != nil { end += 2; isTurkish = true }
                    else { break }
                }
                done = end
                guard isTurkish else { continue }
                if out.isEmpty { out = Array(b) }
                var i = start
                while i + 1 < end {
                    guard let letter = Self.plain(b[i], b[i + 1]) else { i += 1; continue }
                    out[i] = letter
                    out[i + 1] = Self.mark
                    i += 2
                }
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
            var i = 0
            while i < b.count {
                let at = next(Int32(mark), b, i)
                out.append(contentsOf: b[i..<at])
                guard at < b.count else { break }
                if let plain = out.last, let pair = letter(plain) {
                    out[out.count - 1] = pair.0
                    out.append(pair.1)
                } else {
                    out.append(mark)
                }
                i = at + 1
            }
            return String(decoding: out, as: UTF8.self)
        }
    }

    private static func next(_ c: Int32, _ b: UnsafeBufferPointer<UInt8>, _ from: Int) -> Int {
        guard from < b.count, let base = b.baseAddress, let hit = memchr(base + from, c, b.count - from) else { return b.count }
        return UnsafeRawPointer(hit) - UnsafeRawPointer(base)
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
