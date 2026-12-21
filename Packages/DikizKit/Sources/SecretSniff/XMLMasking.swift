import Foundation

/// XML text: property lists and configuration profiles (`.mobileconfig`), Maven `settings.xml`
/// and similar. Same rules as DataKit's profile view, so a thumbnail never shows what the
/// preview hides:
/// - plist: the value of every `<key>` that `SecretNames.isProfileSecretKey` names (`Password`,
///   `SharedSecret`, `XAuthPassword`, `Challenge`; whole dictionaries and arrays under it too),
///   string values that look like a credential (`SecretValues.looksSecretValue`) and, in a
///   configuration profile, every `<data>` block (PKCS#12 identities, keys; a text page cannot
///   tell a public certificate apart, so those are hidden too);
/// - other XML: the text of an element and the value of an attribute whose name is secret
///   (`<password>…</password>`, `password="…"`).
enum XMLMasking {
    /// True for XML text: a declaration, a plist or an element at the start.
    static func isXML(_ text: String) -> Bool {
        let head = text.utf8.prefix(1024)
        guard let first = head.firstIndex(where: { $0 != 32 && $0 != 9 && $0 != 10 && $0 != 13 && $0 != 0xEF && $0 != 0xBB && $0 != 0xBF }) else { return false }
        return head[first] == 60
    }

    /// Fast reject: a property list, or a name that may be secret somewhere in the text.
    static func mayHoldSecrets(_ text: String) -> Bool {
        if text.utf8.prefix(4096).withContiguousStorageIfAvailable({ buf in
            buf.baseAddress.map { memmem($0, buf.count, "<plist", 6) != nil || memmem($0, buf.count, "<!DOCTYPE plist", 15) != nil } ?? false
        }) == true { return true }
        return syllables.contains(text.lowercased())
    }

    /// The first three letters of every secret name fragment and word (`SecretNames.isSecretName`
    /// on an element or attribute name), so the text of a name such as `api-key` holds one.
    // l10n-scan: off (Turkish secret words (detection data))
    static let syllables = NeedleSet(Array(Set((SecretNames.secretFragments + SecretNames.secretWords + ["şifre", "contraseña"])
    // l10n-scan: on
        .map { String($0.lowercased().prefix(3)) } + ["fre"])).sorted())

    static func mask(_ text: String) -> (text: String, count: Int)? {
        var text = text
        return text.withUTF8 { bytes -> (String, Int)? in
            guard let base = bytes.baseAddress, !bytes.isEmpty else { return nil }
            var scanner = Scanner(b: base, n: bytes.count)
            scanner.run()
            guard !scanner.ranges.isEmpty else { return nil }
            let out = MaskedRanges.apply(scanner.ranges, to: base, count: bytes.count)
            return (out.text, out.count)
        }
    }

    private struct Scanner {
        let b: UnsafePointer<UInt8>
        let n: Int
        var ranges: [Range<Int>] = []
        /// The document is a configuration profile (`PayloadType` / `PayloadContent` keys).
        let isProfile: Bool
        let isPlist: Bool

        init(b: UnsafePointer<UInt8>, n: Int) {
            self.b = b; self.n = n
            let head = UnsafeBufferPointer(start: b, count: min(n, 4096))
            isPlist = Self.contains(head, "<plist") || Self.contains(head, "<!DOCTYPE plist")
            isProfile = isPlist && (Self.contains(UnsafeBufferPointer(start: b, count: n), "<key>PayloadType</key>")
                                    || Self.contains(UnsafeBufferPointer(start: b, count: n), "<key>PayloadContent</key>"))
        }

        static func contains(_ buf: UnsafeBufferPointer<UInt8>, _ needle: String) -> Bool {
            guard let base = buf.baseAddress, buf.count > 0 else { return false }
            return memmem(base, buf.count, needle, needle.utf8.count) != nil
        }

        mutating func run() {
            // plist state: is the pending value secret; is each open container secret.
            var pendingSecret = false
            var containers: [Bool] = []
            var i = 0
            while i < n {
                guard let hit = memchr(b + i, 60, n - i) else { break }
                let lt = UnsafeRawPointer(hit) - UnsafeRawPointer(b)
                // Comments, declarations and CDATA are skipped whole.
                if startsWith("<!--", lt) { i = find("-->", lt + 4).map { $0 + 3 } ?? n; continue }
                if startsWith("<?", lt) || startsWith("<!", lt) { i = find(">", lt).map { $0 + 1 } ?? n; continue }
                guard let gt = find(">", lt) else { break }
                let closing = lt + 1 < n && b[lt + 1] == 47
                let selfClosing = gt > lt && b[gt - 1] == 47
                var nameStart = lt + (closing ? 2 : 1)
                var nameEnd = nameStart
                while nameEnd < gt, !isSpace(b[nameEnd]), b[nameEnd] != 47 { nameEnd += 1 }
                if let colon = (nameStart..<nameEnd).last(where: { b[$0] == 58 }) { nameStart = colon + 1 } // ns:name
                let name = String(decoding: UnsafeBufferPointer(start: b + nameStart, count: nameEnd - nameStart), as: UTF8.self)
                if !closing { attributes(nameEnd, gt) }
                i = gt + 1
                guard !closing else {
                    if isPlist, name == "dict" || name == "array" { _ = containers.popLast() }
                    continue
                }
                if isPlist {
                    let inherited = containers.last ?? false
                    switch name {
                    case "key":
                        guard let end = find("</", gt + 1) else { break }
                        let key = String(decoding: UnsafeBufferPointer(start: b + gt + 1, count: end - gt - 1), as: UTF8.self)
                        pendingSecret = SecretNames.isProfileSecretKey(key.trimmingCharacters(in: .whitespacesAndNewlines))
                        i = end
                    case "dict", "array":
                        if !selfClosing { containers.append(pendingSecret || inherited) }
                        pendingSecret = false
                    case "string", "data", "integer", "real", "date":
                        let secret = pendingSecret || inherited
                        pendingSecret = false
                        guard !selfClosing, let end = find("</", gt + 1) else { break }
                        let content = gt + 1..<end
                        if secret || (name == "data" && isProfile) || (name == "string" && looksSecret(content)) {
                            if !content.isEmpty { ranges.append(content) }
                        }
                        i = end
                    default:
                        pendingSecret = false
                    }
                    continue
                }
                // Any other XML: an element with a secret name and text content.
                guard !selfClosing, SecretNames.isSecretName(name), let end = find("<", gt + 1), end > gt + 1 else { continue }
                let content = gt + 1..<end
                if !isBlank(content), !isReference(content) { ranges.append(content) }
                i = end
            }
        }

        /// `name="value"` pairs of a start tag whose name is secret.
        mutating func attributes(_ from: Int, _ gt: Int) {
            var i = from
            while i < gt {
                guard b[i] == 61 else { i += 1; continue }
                var end = i
                while end > from, isSpace(b[end - 1]) { end -= 1 }
                var start = end
                while start > from, !isSpace(b[start - 1]), b[start - 1] != 34, b[start - 1] != 39 { start -= 1 }
                var v = i + 1
                while v < gt, isSpace(b[v]) { v += 1 }
                guard v < gt, b[v] == 34 || b[v] == 39 else { i += 1; continue }
                let quote = b[v]
                var close = v + 1
                while close < gt, b[close] != quote { close += 1 }
                let name = String(decoding: UnsafeBufferPointer(start: b + start, count: end - start), as: UTF8.self)
                let content = v + 1..<close
                if start < end, SecretNames.isSecretName(name), !content.isEmpty, !isReference(content) { ranges.append(content) }
                i = close + 1
            }
        }

        func looksSecret(_ r: Range<Int>) -> Bool {
            guard r.count >= 16 else { return false }
            return SecretValues.looksSecretValue(String(decoding: UnsafeBufferPointer(start: b + r.lowerBound, count: r.count), as: UTF8.self))
        }

        func isBlank(_ r: Range<Int>) -> Bool { r.allSatisfy { isSpace(b[$0]) || b[$0] == 10 || b[$0] == 13 } }

        /// `${x}`, `$X`, `{{ x }}`: not a secret.
        func isReference(_ r: Range<Int>) -> Bool {
            var s = r.lowerBound, e = r.upperBound
            while s < e, isSpace(b[s]) || b[s] == 10 || b[s] == 13 { s += 1 }
            while e > s, isSpace(b[e - 1]) || b[e - 1] == 10 || b[e - 1] == 13 { e -= 1 }
            guard e - s >= 2 else { return false }
            if b[s] == 36, b[s + 1] == 123 { return b[e - 1] == 125 && !(s..<e).contains { b[$0] == 58 } }
            if b[s] == 123, b[s + 1] == 123 { return b[e - 1] == 125 }
            return false
        }

        func startsWith(_ text: String, _ at: Int) -> Bool {
            let t = Array(text.utf8)
            return at + t.count <= n && memcmp(b + at, t, t.count) == 0
        }

        func find(_ text: String, _ from: Int) -> Int? {
            guard from < n, let hit = memmem(b + from, n - from, text, text.utf8.count) else { return nil }
            return UnsafeRawPointer(hit) - UnsafeRawPointer(b)
        }

        func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 }
    }
}

/// Replaces byte ranges of UTF-8 text by the mask. A range that spans lines gets one mask and
/// keeps its line breaks, so line numbers still match the file.
enum MaskedRanges {
    static func apply(_ ranges: [Range<Int>], to b: UnsafePointer<UInt8>, count n: Int) -> (text: String, count: Int) {
        let sorted = ranges.sorted { $0.lowerBound < $1.lowerBound }
        var merged: [Range<Int>] = []
        for r in sorted where !r.isEmpty {
            if let last = merged.last, r.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound)
            } else {
                merged.append(r)
            }
        }
        let maskBytes = Array(EnvMasking.mask.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(n + merged.count * maskBytes.count)
        var last = 0
        for r in merged {
            out.append(contentsOf: UnsafeBufferPointer(start: b + last, count: r.lowerBound - last))
            var masked = false
            var k = r.lowerBound
            while k < r.upperBound {
                var lineEnd = k
                while lineEnd < r.upperBound, b[lineEnd] != 10, b[lineEnd] != 13 { lineEnd += 1 }
                if !masked, (k..<lineEnd).contains(where: { b[$0] != 32 && b[$0] != 9 }) { out.append(contentsOf: maskBytes); masked = true }
                if lineEnd < r.upperBound { out.append(b[lineEnd]) }
                k = lineEnd + 1
            }
            if !masked { out.append(contentsOf: maskBytes) }
            last = r.upperBound
        }
        out.append(contentsOf: UnsafeBufferPointer(start: b + last, count: n - last))
        return (String(decoding: out, as: UTF8.self), merged.count)
    }
}
