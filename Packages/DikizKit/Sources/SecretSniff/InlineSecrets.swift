import Foundation

/// Secrets inside one value of a config file or an XML text: `NAME=value` (`"Env": ["DB_PASSWORD=x"]`),
/// connection strings (`Password=x;Server=a`), flags of a command line (`app --token x`) and
/// headers (`Authorization: Bearer x`). Only names that count as secret keys
/// (`ConfigMasking.isSensitiveKey`); references and placeholders stay.
enum InlineSecrets {
    /// The answers for names seen before.
    struct Seen {
        let keys = CredentialMasking.Memo(), flags = CredentialMasking.Memo()
    }

    static func scan(_ r: Range<Int>, _ b: UnsafePointer<UInt8>, seen: Seen, _ hide: (Range<Int>) -> Void) {
        guard r.count >= 5 else { return }
        assignments(r, b, seen, hide)
        flags(r, b, seen, hide)
        header(r, b, seen.keys, hide)
    }

    /// `NAME=value` anywhere in the text.
    private static func assignments(_ r: Range<Int>, _ b: UnsafePointer<UInt8>, _ seen: Seen, _ hide: (Range<Int>) -> Void) {
        guard var eq = index(of: 61, r, b) else { return }
        var lineEnd = r.lowerBound, isConnection = false
        while true {
            if eq >= lineEnd {
                // `Password=correct horse;Server=a`: in a connection string only ";" ends a value.
                let from = lineEnd
                lineEnd = index(of: 10, eq..<r.upperBound, b) ?? r.upperBound
                isConnection = index(of: 59, from..<lineEnd, b) != nil
            }
            var next = eq + 1
            var end = eq
            if isConnection { while end > r.lowerBound, isSpace(b[end - 1]) { end -= 1 } }
            var start = end
            while start > r.lowerBound, end - start < 128, isNameByte(b[start - 1]) { start -= 1 }
            let isFlag = start < end && b[start] == 45                          // --password=x
            while start < end, b[start] == 45 { start += 1 }
            var v = eq + 1
            if isConnection { while v < r.upperBound, isSpace(b[v]) { v += 1 } }
            if start < end, v < r.upperBound, b[v] != 61, isFlag ? isSensitiveFlag(start..<end, b, seen) : isSensitive(start..<end, b, seen.keys) {
                var stop = v
                // The value may be quoted, with the quote escaped in a JSON string.
                if b[stop] == 92, stop + 1 < r.upperBound { stop += 1 }
                if b[stop] == 34 || b[stop] == 39 {
                    let quote = b[stop]
                    v = stop + 1
                    stop = v
                    while stop < r.upperBound, b[stop] != quote { stop += 1 }
                    next = min(stop + 1, r.upperBound)
                    if stop > v, stop < r.upperBound, b[stop - 1] == 92 { stop -= 1 }
                } else {
                    stop = v
                    while stop < r.upperBound, isConnection ? b[stop] != 59 && b[stop] != 10 : !isSpace(b[stop]) && b[stop] != 38 && b[stop] != 34 && b[stop] != 39 && b[stop] != 10 {
                        stop = afterTemplate(stop, r.upperBound, b) ?? stop + 1
                    }
                    next = stop
                }
                emit(v..<stop, b, hide)
            }
            guard next < r.upperBound, let following = index(of: 61, next..<r.upperBound, b) else { return }
            eq = following
        }
    }

    /// `--token value`, `-password value`.
    private static func flags(_ r: Range<Int>, _ b: UnsafePointer<UInt8>, _ seen: Seen, _ hide: (Range<Int>) -> Void) {
        var from = r.lowerBound
        while let at = index(of: 45, from..<r.upperBound, b) {
            var i = at
            while i < r.upperBound, b[i] == 45 { i += 1 }
            let start = i
            while i < r.upperBound, isNameByte(b[i]) { i += 1 }
            from = max(i, at + 1)
            guard at == r.lowerBound || isSpace(b[at - 1]) || b[at - 1] == 34 || b[at - 1] == 39, i > start, i < r.upperBound, isSpace(b[i]) else { continue }
            var v = i
            while v < r.upperBound, isSpace(b[v]) { v += 1 }
            guard v < r.upperBound, b[v] != 45, isSensitiveFlag(start..<i, b, seen) else { continue }
            var stop = v
            if b[v] == 34 || b[v] == 39 {
                v += 1
                stop = v
                while stop < r.upperBound, b[stop] != b[v - 1] { stop += 1 }
            } else {
                while stop < r.upperBound, !isSpace(b[stop]), b[stop] != 34, b[stop] != 39, b[stop] != 10 { stop = afterTemplate(stop, r.upperBound, b) ?? stop + 1 }
            }
            emit(v..<stop, b, hide)
            from = max(stop, from)
        }
    }

    /// `Authorization: Bearer x`, `X-Api-Key: x` as the whole text or after a quote: one word, so a
    /// label with a sentence after it (`Password: at least 8 characters`) stays.
    private static func header(_ r: Range<Int>, _ b: UnsafePointer<UInt8>, _ keys: CredentialMasking.Memo, _ hide: (Range<Int>) -> Void) {
        var from = r.lowerBound
        while let colon = index(of: 58, from..<r.upperBound, b) {
            from = colon + 1
            var start = colon
            while start > r.lowerBound, colon - start < 128, isNameByte(b[start - 1]) { start -= 1 }
            guard start < colon, start == r.lowerBound || b[start - 1] == 34 || b[start - 1] == 39,
                  from < r.upperBound, b[from] != 47, isSensitive(start..<colon, b, keys) else { continue }
            let quote: UInt8 = start == r.lowerBound ? 0 : b[start - 1]
            var v = from
            while v < r.upperBound, isSpace(b[v]) { v += 1 }
            var stop = v
            while stop < r.upperBound, b[stop] != 10, quote == 0 || b[stop] != quote { stop += 1 }
            if stop < r.upperBound, stop > v, b[stop - 1] == 92 { stop -= 1 }       // an escaped quote
            let value = withoutScheme(v..<stop, b)
            guard !value.isEmpty, !value.contains(where: { isSpace(b[$0]) }) else { continue }
            emit(value, b, hide)
            from = max(from, stop)
        }
    }

    /// The end of a `{{ template }}` that starts at `i`: its spaces do not end a value.
    private static func afterTemplate(_ i: Int, _ e: Int, _ b: UnsafePointer<UInt8>) -> Int? {
        guard b[i] == 123, i + 1 < e, b[i + 1] == 123, let hit = memmem(b + i, min(e - i, 512), "}}", 2) else { return nil }
        return UnsafeRawPointer(hit) - UnsafeRawPointer(b) + 2
    }

    private static func emit(_ r: Range<Int>, _ b: UnsafePointer<UInt8>, _ hide: (Range<Int>) -> Void) {
        guard !r.isEmpty, !ConfigMasking.isHarmless(Substring(text(r.lowerBound..<min(r.upperBound, r.lowerBound + 512), b))) else { return }
        let m = CredentialMasking.maskBytes
        if r.count == m.count, memcmp(b + r.lowerBound, m, m.count) == 0 { return }
        hide(r)
    }

    /// The range after `Bearer `, `Basic `, `Token ` or `Digest `; the scheme word stays readable.
    static func withoutScheme(_ r: Range<Int>, _ b: UnsafePointer<UInt8>) -> Range<Int> {
        guard r.count > 6 else { return r }                                     // "basic " and "token " are the shortest
        let first = b[r.lowerBound] | 0x20
        guard first == 98 || first == 116 || first == 100 else { return r }     // b t d
        for scheme in CredentialMasking.authSchemes where r.count > scheme.count {
            guard (0..<scheme.count).allSatisfy({ b[r.lowerBound + $0] | 0x20 == scheme[$0] }) else { continue }
            var v = r.lowerBound + scheme.count
            while v < r.upperBound, b[v] == 32 { v += 1 }
            return v < r.upperBound ? v..<r.upperBound : r
        }
        return r
    }

    /// `--token`, `-password` as the whole text: the next item is a secret.
    static func isFlag(_ r: Range<Int>, _ b: UnsafePointer<UInt8>, seen: Seen) -> Bool {
        guard r.count >= 4, r.count <= 128, b[r.lowerBound] == 45 else { return false }
        var name = r
        while !name.isEmpty, b[name.lowerBound] == 45 { name = name.lowerBound + 1..<name.upperBound }
        guard !name.isEmpty, index(of: 61, name, b) == nil, index(of: 32, name, b) == nil else { return false }
        return isSensitiveFlag(name, b, seen)
    }

    private static func isSensitive(_ r: Range<Int>, _ b: UnsafePointer<UInt8>, _ keys: CredentialMasking.Memo) -> Bool {
        let bytes = UnsafeBufferPointer(start: b + r.lowerBound, count: r.count)
        return SecretNames.mayBeSensitive(bytes) && keys.answer(bytes) { ConfigMasking.isSensitiveKey(Substring(text(r, b))) }
    }

    private static func isSensitiveFlag(_ r: Range<Int>, _ b: UnsafePointer<UInt8>, _ seen: Seen) -> Bool {
        let bytes = UnsafeBufferPointer(start: b + r.lowerBound, count: r.count)
        return SecretNames.mayBeSensitive(bytes) && seen.flags.answer(bytes) { SecretNames.isSensitiveVariable(bytes: bytes) }
    }

    private static func text(_ r: Range<Int>, _ b: UnsafePointer<UInt8>) -> String {
        String(decoding: UnsafeBufferPointer(start: b + r.lowerBound, count: r.count), as: UTF8.self)
    }

    private static func index(of c: UInt8, _ r: Range<Int>, _ b: UnsafePointer<UInt8>) -> Int? {
        guard !r.isEmpty, let hit = memchr(b + r.lowerBound, Int32(c), r.count) else { return nil }
        return UnsafeRawPointer(hit) - UnsafeRawPointer(b)
    }

    static func isNameByte(_ c: UInt8) -> Bool {
        (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 45 || c == 46 || c == TurkishNames.mark
    }

    private static func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 }
}
