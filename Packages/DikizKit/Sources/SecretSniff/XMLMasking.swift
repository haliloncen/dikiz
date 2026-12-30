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
///   (`<password>…</password>`, `password="…"`), CDATA and nested values included, and the value
///   that belongs to a secret name (`<add key="Password" value="…"/>`,
///   `<property name="password">…</property>`, `<param-name>…</param-name><param-value>…`);
/// - in both, secrets inside a text (`InlineSecrets`: connection strings, `NAME=value`, flags) and
///   commented-out elements.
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
            scanner.run(0, bytes.count)
            guard !scanner.ranges.isEmpty else { return nil }
            let out = MaskedRanges.apply(scanner.ranges, to: base, count: bytes.count)
            return (out.text, out.count)
        }
    }

    private struct Scanner {
        let b: UnsafePointer<UInt8>
        let n: Int
        var ranges: [Range<Int>] = []
        let keyMemo = CredentialMasking.Memo()
        /// The document is a configuration profile (`PayloadType` / `PayloadContent` keys).
        let isProfile: Bool
        let isPlist: Bool
        /// Names of secret elements that have no end tag (malformed text).
        var unclosed: Set<String> = []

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

        mutating func run(_ from: Int, _ n: Int) {
            // plist state: is the pending value secret; is each open container secret; was the last
            // string a flag whose value is the next one (`ProgramArguments`).
            var pendingSecret = false, afterFlag = false
            var containers: [Bool] = []
            // Other XML: the last `<name>` or `<key>` named a secret, so the `<value>` next to it is one.
            var namedSecret = false
            var i = from
            while i < n {
                guard let hit = memchr(b + i, 60, n - i) else { break }
                let lt = UnsafeRawPointer(hit) - UnsafeRawPointer(b)
                if !isPlist, lt > i { inline(i..<lt) }
                if startsWith("<!--", lt) {
                    let end = find("-->", lt + 4, n) ?? n
                    comment(lt + 4..<end)
                    i = min(end + 3, n)
                    continue
                }
                if startsWith("<![CDATA[", lt) {
                    let end = find("]]>", lt + 9, n) ?? n
                    credentials(lt + 9..<end)
                    i = min(end + 3, n)
                    continue
                }
                if startsWith("<?", lt) || startsWith("<!", lt) { i = find(">", lt, n).map { $0 + 1 } ?? n; continue }
                guard let gt = tagEnd(lt, n) else { break }
                let closing = lt + 1 < n && b[lt + 1] == 47
                let selfClosing = gt > lt && b[gt - 1] == 47
                let (name, nameEnd) = tagName(lt + (closing ? 2 : 1), gt)
                let holdsValue = closing ? false : attributes(nameEnd, gt)
                i = gt + 1
                guard !closing else {
                    if isPlist, name == "dict" || name == "array" { _ = containers.popLast(); afterFlag = false }
                    continue
                }
                if isPlist {
                    let inherited = containers.last ?? false
                    switch name {
                    case "key":
                        guard let end = find("</", gt + 1, n) else { break }
                        let key = text(gt + 1..<end)
                        pendingSecret = SecretNames.isProfileSecretKey(key.trimmingCharacters(in: .whitespacesAndNewlines))
                        i = end
                    case "dict", "array":
                        if !selfClosing { containers.append(pendingSecret || inherited) }
                        pendingSecret = false
                        afterFlag = false
                    case "string", "data", "integer", "real", "date":
                        let secret = pendingSecret || inherited || afterFlag
                        pendingSecret = false
                        afterFlag = false
                        guard !selfClosing, let end = find("</", gt + 1, n) else { break }
                        let content = gt + 1..<end
                        if secret || (name == "data" && isProfile) || (name == "string" && looksSecret(content)) {
                            if !content.isEmpty { ranges.append(content) }
                        } else if name == "string" {
                            afterFlag = InlineSecrets.isFlag(content, b)
                            inline(content)
                        }
                        i = end
                    default:
                        pendingSecret = false
                    }
                    continue
                }
                // Any other XML: the content of an element with a secret name, of one that holds the
                // value of a secret name, or of the `<value>` after such a `<name>`.
                guard !selfClosing else { continue }
                let isSecret = SecretNames.isSecretName(name)
                let lower = name.lowercased()
                let isValue = namedSecret && lower.hasSuffix("value")
                if isSecret || holdsValue || isValue {
                    if isValue { namedSecret = false }
                    let isStrong = isSecret && SecretNames.isStrongSecretName(name)
                    if let next = content(of: name, gt + 1, n, isStrong ? .everything : (isSecret || isValue ? .text : .value), isLabel: !isSecret && isLabel(lower, nameEnd..<gt)) { i = next }
                } else if lower.hasSuffix("name") || lower.hasSuffix("key"), let end = find("<", gt + 1, n) {
                    namedSecret = end - gt <= 256 && SecretNames.isSecretName(text(gt + 1..<end))
                }
            }
            if !isPlist, i < n { inline(i..<n) }
        }

        enum Hidden {
            /// The text of the element itself, up to its first child.
            case text
            /// Also the text of a `<value>` in it (`<property name="password"><value>…`).
            case value
            /// Every text in it except settings (`<file>`, `<type>`).
            case everything
        }

        /// Hides the content of the element `name` that starts at `from`; returns where its end tag
        /// begins, nil when there is nothing to skip.
        mutating func content(of name: String, _ from: Int, _ n: Int, _ hidden: Hidden, isLabel: Bool) -> Int? {
            guard let first = find("<", from, n) else { return nil }
            // Text up to the first tag, whatever follows.
            guard let end = endTag(of: name, from, n) else { hide(from..<first, isLabel: isLabel); return first }
            var i = from
            var inner: [Bool] = []                                             // open child elements: is their text hidden
            while i < end {
                let lt = find("<", i, end) ?? end
                if inner.last ?? true { hide(i..<lt, isLabel: isLabel) } else { inline(i..<lt) }
                guard lt < end else { break }
                if startsWith("<![CDATA[", lt) {
                    let stop = find("]]>", lt + 9, end) ?? end
                    if inner.last ?? true { hide(lt + 9..<stop, isLabel: isLabel) } else { credentials(lt + 9..<stop) }
                    i = min(stop + 3, end)
                } else if startsWith("<!--", lt) {
                    let stop = find("-->", lt + 4, end) ?? end
                    comment(lt + 4..<stop)
                    i = min(stop + 3, end)
                } else if let gt = tagEnd(lt, end) {
                    if hidden == .text { return lt }
                    if b[lt + 1] == 47 { _ = inner.popLast() } else {
                        let (child, nameEnd) = tagName(lt + 1, gt)
                        let holdsValue = attributes(nameEnd, gt, isSecret: hidden == .everything)
                        if b[gt - 1] != 47 {
                            inner.append(hidden == .everything ? !ConfigMasking.isSetting(child)
                                : holdsValue || SecretNames.isSecretName(child) || ["value", "val", "string"].contains(child.lowercased()))
                        }
                    }
                    i = gt + 1
                } else {
                    break
                }
            }
            return end
        }

        /// UI texts have names such as `forgot_password` (Android `<string name>`, .NET `.resx`):
        /// there only a value that looks like a token is hidden.
        func isLabel(_ name: String, _ tag: Range<Int>) -> Bool {
            name == "string" || (name == "data" && find("xml:space", tag.lowerBound, tag.upperBound) != nil)
        }

        mutating func hide(_ r: Range<Int>, isLabel: Bool = false) {
            guard !isBlank(r), !isReference(r) else { return }
            if isLabel {
                let value = text(r).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.contains(" "), value.count >= 20 || value.contains(where: \.isNumber) else { return }
            }
            ranges.append(r)
        }

        /// Secrets inside a text that is not hidden as a whole.
        mutating func inline(_ r: Range<Int>) {
            var found: [Range<Int>] = []
            InlineSecrets.scan(r, b, keys: keyMemo) { found.append($0) }
            ranges += found
        }

        /// CDATA: a script or a config text, by the rules of plain text.
        mutating func credentials(_ r: Range<Int>) {
            guard !r.isEmpty, ConfigMasking.markers.contains(in: b + r.lowerBound, count: r.count) else { return }
            for hit in CredentialMasking.ranges(in: Array(UnsafeBufferPointer(start: b + r.lowerBound, count: r.count)), mode: .text) {
                ranges.append(r.lowerBound + hit.lowerBound..<r.lowerBound + hit.upperBound)
            }
        }

        /// A comment may hold prose or a commented-out element.
        mutating func comment(_ r: Range<Int>) {
            guard !r.isEmpty else { return }
            credentials(r)
            if memchr(b + r.lowerBound, 60, r.count) != nil { run(r.lowerBound, r.upperBound) }
        }

        func text(_ r: Range<Int>) -> String { String(decoding: UnsafeBufferPointer(start: b + r.lowerBound, count: r.count), as: UTF8.self) }

        /// The local name of the tag at `from` (`ns:name`), and where it ends.
        func tagName(_ from: Int, _ gt: Int) -> (String, Int) {
            var start = from
            var end = from
            while end < gt, !isSpace(b[end]), b[end] != 47, b[end] != 10 { if b[end] == 58 { start = end + 1 }; end += 1 }
            return (text(min(start, end)..<end), end)
        }

        /// The `>` that ends the tag at `lt`; one inside a quoted attribute value does not.
        mutating func tagEnd(_ lt: Int, _ n: Int) -> Int? {
            var from = lt + 1
            while let gt = find(">", from, n) {
                // The first quoted value that is still open at this `>`.
                var i = from, open: Int?
                while i < gt {
                    if b[i] == 34 || b[i] == 39, i > lt, b[i - 1] == 61 || isSpace(b[i - 1]) {
                        guard let close = firstIndex(of: b[i], i + 1, n) else { return gt }
                        if close > gt { open = close; break }
                        i = close
                    }
                    i += 1
                }
                guard let open else { return gt }
                from = open + 1
            }
            return nil
        }

        /// The end tag of `name`; a name without one is looked up only once.
        mutating func endTag(of name: String, _ from: Int, _ n: Int) -> Int? {
            guard !unclosed.contains(name) else { return nil }
            let tag = Array("</".utf8), word = Array(name.utf8)
            var i = from
            while let at = tag.withUnsafeBufferPointer({ find($0, i, n) }) {
                var s = at + 2
                // `</ns:name>`
                var k = s
                while k < n, b[k] != 62, !isSpace(b[k]) { if b[k] == 58 { s = k + 1 }; k += 1 }
                if k - s == word.count, memcmp(b + s, word, word.count) == 0 { return at }
                i = max(k, at + 2)
            }
            unclosed.insert(name)
            return nil
        }

        /// The `name="value"` pairs of a start tag: hides the values of secret names, and `value="…"`
        /// next to `name="Password"` or `key="Password"`. True when the element names a secret whose
        /// value is its text. `isSecret`: the tag is inside a secret element.
        mutating func attributes(_ from: Int, _ gt: Int, isSecret: Bool = false) -> Bool {
            var i = from
            var namesSecret = isSecret
            var values: [Range<Int>] = []
            while i < gt {
                guard b[i] == 61 else { i += 1; continue }
                var end = i
                while end > from, isSpace(b[end - 1]) || b[end - 1] == 10 { end -= 1 }
                var start = end
                while start > from, !isSpace(b[start - 1]), b[start - 1] != 10, b[start - 1] != 34, b[start - 1] != 39 { start -= 1 }
                var v = i + 1
                while v < gt, isSpace(b[v]) || b[v] == 10 { v += 1 }
                guard v < gt, b[v] == 34 || b[v] == 39 else { i += 1; continue }
                let quote = b[v]
                var close = v + 1
                while close < gt, b[close] != quote { close += 1 }
                let name = text(start..<end)
                let content = v + 1..<close
                i = close + 1
                guard start < end, !content.isEmpty else { continue }
                if SecretNames.isSecretName(name) {
                    if !isReference(content) { ranges.append(content) }
                    continue
                }
                switch name.lowercased() {
                case "name", "key", "property": if content.count <= 256, SecretNames.isSecretName(text(content)) { namesSecret = true }
                case "value", "content", "default": values.append(content)
                default: break
                }
                inline(content)
            }
            guard namesSecret else { return false }
            for r in values where !isReference(r) { ranges.append(r) }
            return values.isEmpty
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

        func find(_ needle: StaticString, _ from: Int, _ end: Int) -> Int? {
            guard from < end, let hit = memmem(b + from, end - from, needle.utf8Start, needle.utf8CodeUnitCount) else { return nil }
            return UnsafeRawPointer(hit) - UnsafeRawPointer(b)
        }

        func find(_ needle: UnsafeBufferPointer<UInt8>, _ from: Int, _ end: Int) -> Int? {
            guard from < end, let base = needle.baseAddress, let hit = memmem(b + from, end - from, base, needle.count) else { return nil }
            return UnsafeRawPointer(hit) - UnsafeRawPointer(b)
        }

        func firstIndex(of c: UInt8, _ from: Int, _ end: Int) -> Int? {
            guard from < end, let hit = memchr(b + from, Int32(c), end - from) else { return nil }
            return UnsafeRawPointer(hit) - UnsafeRawPointer(b)
        }

        func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 }
    }
}

/// Replaces byte ranges of UTF-8 text by the mask. A range that spans lines gets one mask and
/// keeps its line breaks, so line numbers still match the file. `quoted`: starts of ranges whose
/// mask gets double quotes (a number in JSON), so the text stays valid.
enum MaskedRanges {
    static func apply(_ ranges: [Range<Int>], to b: UnsafePointer<UInt8>, count n: Int, quoted: Set<Int> = []) -> (text: String, count: Int) {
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
            let quote: [UInt8] = quoted.contains(r.lowerBound) ? [34] : []
            var k = r.lowerBound
            while k < r.upperBound {
                var lineEnd = k
                while lineEnd < r.upperBound, b[lineEnd] != 10, b[lineEnd] != 13 { lineEnd += 1 }
                if !masked, (k..<lineEnd).contains(where: { b[$0] != 32 && b[$0] != 9 }) { out += quote + maskBytes + quote; masked = true }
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
