import Foundation

/// MHTML (RFC 2557 MIME `multipart/related` web archive) reader. Parts are decoded in memory
/// (base64, quoted-printable, 7bit/8bit/binary); the root HTML is sanitized (no scripts,
/// frames, objects, handlers) and every resource it references is inlined as a `data:` URL.
/// Nothing is written to disk and nothing is fetched.
public struct MHTMLArchive {
    public struct Part {
        public var headers: [String: String]
        public var body: Data
        public var contentType: String { (headers["content-type"].map { MHTMLArchive.mainValue($0) } ?? "text/plain").lowercased() }
        public var charset: String? { headers["content-type"].flatMap { MHTMLArchive.parameter("charset", in: $0) } }
        public var location: String? { headers["content-location"]?.trimmingCharacters(in: .whitespaces) }
        public var contentID: String? {
            headers["content-id"].map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " <>\t")) }
        }
        public var text: String { MHTMLArchive.decodeText(body, charset: charset) }
    }

    public let headers: [String: String]
    public let parts: [Part]
    public let rootIndex: Int?
    /// First part with a given Content-ID or Content-Location.
    private let indexByID: [String: Int]
    private let indexByLocation: [String: Int]

    init(headers: [String: String], parts: [Part], rootIndex: Int?) {
        self.headers = headers
        self.parts = parts
        self.rootIndex = rootIndex
        var ids: [String: Int] = [:], locations: [String: Int] = [:]
        for (i, part) in parts.enumerated() {
            if let id = part.contentID, ids[id] == nil { ids[id] = i }
            if let location = part.location, locations[location] == nil { locations[location] = i }
        }
        indexByID = ids
        indexByLocation = locations
    }

    public var subject: String? { headers["subject"].map { MHTMLArchive.decodeEncodedWords($0) } }
    public var snapshotLocation: String? { headers["snapshot-content-location"] ?? root?.location }
    public var root: Part? { rootIndex.map { parts[$0] } }

    static let maxParts = 5_000
    static let maxInlinedBytes = 64 * 1024 * 1024

    // MARK: Parsing

    public static func parse(_ data: Data) -> MHTMLArchive? {
        let bytes = [UInt8](data)
        guard let (topHeaders, bodyStart) = parseHeaders(bytes, from: 0), !topHeaders.isEmpty else { return nil }
        let ctype = topHeaders["content-type"] ?? ""
        var parts: [Part] = []
        if mainValue(ctype).lowercased().hasPrefix("multipart/"), let boundary = parameter("boundary", in: ctype), !boundary.isEmpty {
            parts = splitParts(bytes, from: bodyStart, boundary: boundary)
        } else {
            let body = Array(bytes[min(bodyStart, bytes.count)...])
            parts = [Part(headers: topHeaders, body: decodeBody(body, encoding: topHeaders["content-transfer-encoding"]))]
        }
        guard !parts.isEmpty else { return nil }
        var root: Int?
        if let start = parameter("start", in: ctype)?.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) {
            root = parts.firstIndex { $0.contentID == start }
        }
        if root == nil { root = parts.firstIndex { $0.contentType == "text/html" || $0.contentType == "application/xhtml+xml" } }
        if root == nil { root = parts.firstIndex { $0.contentType.hasPrefix("text/") } }
        return MHTMLArchive(headers: topHeaders, parts: parts, rootIndex: root)
    }

    /// RFC 822 headers with folding, from `start` to the blank line, at most to `end`. Returns (headers, body offset).
    static func parseHeaders(_ b: [UInt8], from start: Int, to end: Int? = nil) -> ([String: String], Int)? {
        let stop = end ?? b.count
        var headers: [String: String] = [:]
        var i = start
        var lastKey: String?
        var lines = 0
        while i < stop {
            var e = i
            while e < stop && b[e] != 10 { e += 1 }
            var line = b[i..<e]
            if line.last == 13 { line = line.dropLast() }
            let next = min(e + 1, stop)
            if line.isEmpty { return (headers, next) }
            lines += 1
            if lines > 2_000 { return (headers, next) }
            if line.first == 32 || line.first == 9, let key = lastKey {
                headers[key, default: ""] += " " + String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespaces)
            } else if let colon = line.firstIndex(of: 58) {
                let key = String(decoding: line[line.startIndex..<colon], as: UTF8.self).lowercased().trimmingCharacters(in: .whitespaces)
                let value = String(decoding: line[(colon + 1)...], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                if headers[key] == nil { headers[key] = value }
                lastKey = key
            } else if headers.isEmpty {
                return nil // not a header block
            }
            i = next
        }
        return (headers, stop)
    }

    static func splitParts(_ b: [UInt8], from start: Int, boundary: String) -> [Part] {
        let delimiter = Array("--\(boundary)".utf8)
        var parts: [Part] = []
        // Find every line that starts with the delimiter.
        var positions: [(start: Int, end: Int, final: Bool)] = []
        var i = start
        while i < b.count && positions.count <= maxParts {
            var e = i
            while e < b.count && b[e] != 10 { e += 1 }
            if e - i >= delimiter.count, b[i] == 45, b[i + 1] == 45, Array(b[i..<(i + delimiter.count)]) == delimiter {
                let after = i + delimiter.count
                let final = after + 1 < b.count && b[after] == 45 && b[after + 1] == 45
                positions.append((i, min(e + 1, b.count), final))
                if final { break }
            }
            i = e + 1
        }
        for k in 0..<positions.count where !positions[k].final {
            let partStart = positions[k].end
            var partEnd = k + 1 < positions.count ? positions[k + 1].start : b.count
            // The CRLF before a delimiter belongs to the delimiter.
            if partEnd > partStart && b[partEnd - 1] == 10 { partEnd -= 1 }
            if partEnd > partStart && b[partEnd - 1] == 13 { partEnd -= 1 }
            guard partEnd >= partStart, let (headers, bodyStart) = parseHeaders(b, from: partStart, to: partEnd) else { continue }
            let body = bodyStart < partEnd ? Array(b[bodyStart..<partEnd]) : []
            parts.append(Part(headers: headers, body: decodeBody(body, encoding: headers["content-transfer-encoding"])))
        }
        return parts
    }

    static func decodeBody(_ body: [UInt8], encoding: String?) -> Data {
        switch encoding?.lowercased().trimmingCharacters(in: .whitespaces) {
        case "base64":
            let compact = body.filter { !($0 == 10 || $0 == 13 || $0 == 32 || $0 == 9) }
            return Data(base64Encoded: Data(compact), options: [.ignoreUnknownCharacters]) ?? Data()
        case "quoted-printable":
            return decodeQuotedPrintable(body)
        default:
            return Data(body)
        }
    }

    static func hexValue(_ c: UInt8) -> UInt8? {
        switch c {
        case 48...57: return c - 48
        case 65...70: return c - 55
        case 97...102: return c - 87
        default: return nil
        }
    }

    static func decodeQuotedPrintable(_ b: [UInt8]) -> Data {
        var out = [UInt8]()
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            let c = b[i]
            if c == 61 /* = */ {
                if i + 1 < b.count && b[i + 1] == 10 { i += 2; continue }
                if i + 2 < b.count && b[i + 1] == 13 && b[i + 2] == 10 { i += 3; continue }
                if i + 2 < b.count, let h = hexValue(b[i + 1]), let l = hexValue(b[i + 2]) {
                    out.append(h << 4 | l); i += 3; continue
                }
            }
            out.append(c)
            i += 1
        }
        return Data(out)
    }

    static func mainValue(_ header: String) -> String {
        String(header.split(separator: ";", maxSplits: 1).first ?? "").trimmingCharacters(in: .whitespaces)
    }

    static func parameter(_ name: String, in header: String) -> String? {
        for piece in header.split(separator: ";").dropFirst() {
            let kv = piece.split(separator: "=", maxSplits: 1)
            guard kv.count == 2, kv[0].trimmingCharacters(in: .whitespaces).lowercased() == name else { continue }
            return kv[1].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return nil
    }

    static func decodeText(_ data: Data, charset: String?) -> String {
        if let cs = charset?.lowercased(), cs != "utf-8" && cs != "utf8" {
            let cf = CFStringConvertIANACharSetNameToEncoding(cs as CFString)
            if cf != kCFStringEncodingInvalidId {
                let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
                if let s = String(data: data, encoding: enc) { return s }
            }
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    /// `=?utf-8?B?...?=` / `=?utf-8?Q?...?=` in headers (Subject).
    static func decodeEncodedWords(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        var out = ""
        var rest = Substring(s)
        var guardCount = 0
        while let start = rest.range(of: "=?"), guardCount < 200 {
            guardCount += 1
            out += rest[..<start.lowerBound]
            let tail = rest[start.upperBound...]
            let comps = tail.split(separator: "?", maxSplits: 2, omittingEmptySubsequences: false)
            guard comps.count == 3, let end = comps[2].range(of: "?=") else {
                out += "=?"
                rest = tail
                continue
            }
            let charset = String(comps[0]), mode = comps[1].uppercased(), text = String(comps[2][..<end.lowerBound])
            let data: Data?
            if mode == "B" { data = Data(base64Encoded: text, options: .ignoreUnknownCharacters) }
            else { data = decodeQuotedPrintable(Array(text.replacingOccurrences(of: "_", with: " ").utf8)) }
            out += data.map { decodeText($0, charset: charset) } ?? ""
            rest = comps[2][end.upperBound...]
        }
        return out + rest
    }

    // MARK: Resources

    func partIndex(for reference: String, base: String?) -> Int? {
        let ref = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        if ref.isEmpty { return nil }
        if ref.lowercased().hasPrefix("cid:") {
            let id = String(ref.dropFirst(4))
            // Chromium stores inline <style> blocks as parts with `Content-Location: cid:css-…`
            // and no Content-ID.
            return indexByID[id] ?? id.removingPercentEncoding.flatMap { indexByID[$0] } ?? indexByLocation[ref]
        }
        if let i = indexByLocation[ref] { return i }
        let noFragment = ref.split(separator: "#", maxSplits: 1).first.map(String.init) ?? ref
        if let i = indexByLocation[noFragment] { return i }
        if let base, let baseURL = URL(string: base), let abs = URL(string: noFragment, relativeTo: baseURL)?.absoluteString {
            return indexByLocation[abs]
        }
        return nil
    }

    static func dataURI(_ part: Part) -> String {
        "data:\(part.contentType);base64,\(part.body.base64EncodedString())"
    }

    /// CSS with `url(...)` resolved to data: URLs (unknown ones removed) and `@import` inlined.
    func rewriteCSS(_ css: String, base: String?, budget: inout Int, depth: Int = 0) -> String {
        let box = Box(budget)
        defer { budget = box.value }
        let result = CSSRewriter.rewrite(css, url: { reference in
            if reference.lowercased().hasPrefix("data:") {
                return HTMLSanitizer.isScriptURL(reference) ? "none" : CSSRewriter.quoted(reference)
            }
            guard let i = partIndex(for: reference, base: base), parts[i].body.count * 4 / 3 < box.value else { return "none" }
            box.value -= parts[i].body.count * 4 / 3
            return "url(\"\(MHTMLArchive.dataURI(parts[i]))\")"
        }, importing: { reference in
            guard depth < 3, let i = partIndex(for: reference, base: base), parts[i].contentType == "text/css",
                  parts[i].body.count < box.value else { return "" }
            box.value -= parts[i].body.count
            return rewriteCSS(parts[i].text, base: baseLocation(of: parts[i]) ?? base, budget: &box.value, depth: depth + 1)
        })
        // Old IE "expression(" and "behavior:" are inert in WebKit; strip "javascript:" anyway.
        return result.replacingOccurrences(of: "javascript:", with: "", options: .caseInsensitive)
    }

    /// Base for relative references in a part; a `cid:` location is an id, not a base.
    private func baseLocation(of part: Part) -> String? {
        part.location.flatMap { $0.lowercased().hasPrefix("cid:") ? nil : $0 }
    }

    // MARK: Rendering

    /// Sanitized HTML page (our wrapper, CSP, banner) and its title.
    public func renderPage(language: String? = nil) -> (html: String, title: String?) {
        guard let root else {
            return (MarkdownPage.wrap(body: "<p>\(HTMLText.escape(MDStrings.text(.emptyDocument, language: language)))</p>", title: "MHTML"), nil)
        }
        let base = root.location
        let source = root.text
        let title = MHTMLArchive.extractTitle(source) ?? subject
        if !root.contentType.contains("html") {
            let body = "<pre>\(HTMLText.escape(source))</pre>"
            return (MarkdownPage.wrap(body: body, title: title ?? "MHTML"), title)
        }
        var policy = HTMLSanitizer.Policy(allowedTags: nil, allowedAttributes: nil)
        policy.rootAttributeNames = ["class", "id", "style", "dir", "lang", "bgcolor"]
        let archive = self
        let budgetBox = Box(MHTMLArchive.maxInlinedBytes)
        policy.rewriteCSS = { css in archive.rewriteCSS(css, base: base, budget: &budgetBox.value) }
        policy.rewriteURL = { value, tag, attr in
            if value.hasPrefix("#") { return value }
            if let i = archive.partIndex(for: value, base: base) {
                let part = archive.parts[i]
                let isResource = part.contentType.hasPrefix("image/") || part.contentType.hasPrefix("font/")
                    || part.contentType.hasPrefix("audio/") || part.contentType.hasPrefix("video/")
                    || part.contentType == "application/font-woff" || part.contentType == "image/svg+xml"
                if isResource && attr != "href" && part.body.count * 4 / 3 < budgetBox.value {
                    budgetBox.value -= part.body.count * 4 / 3
                    return MHTMLArchive.dataURI(part)
                }
            }
            if attr == "href" && tag == "a" {
                let lower = value.lowercased()
                return lower.hasPrefix("http:") || lower.hasPrefix("https:") || lower.hasPrefix("mailto:") ? value : nil
            }
            if value.lowercased().hasPrefix("data:image/") { return value }
            return nil
        }
        policy.linkReplacement = { attrs in
            let rel = attrs.first { $0.0 == "rel" }?.1.lowercased() ?? ""
            guard rel.contains("stylesheet"), let href = attrs.first(where: { $0.0 == "href" })?.1,
                  let i = archive.partIndex(for: href, base: base) else { return nil }
            let part = archive.parts[i]
            guard part.body.count < budgetBox.value else { return nil }
            budgetBox.value -= part.body.count
            let css = archive.rewriteCSS(part.text, base: archive.baseLocation(of: part) ?? base, budget: &budgetBox.value)
            let media = attrs.first { $0.0 == "media" }?.1
            let mediaAttr = media.map { " media=\"\(HTMLText.escape($0))\"" } ?? ""
            return "<style\(mediaAttr)>\(HTMLSanitizer.escapeStyleContent(css))</style>"
        }
        var sanitizer = HTMLSanitizer(policy: policy)
        let sanitized = sanitizer.feed(source) + sanitizer.closeAll()
        // Selectors such as `body.home` or `html.dark` need the page's own attributes.
        let htmlAttributes = sanitizer.rootAttributes["html"] ?? "", bodyAttributes = sanitizer.rootAttributes["body"] ?? ""
        let hasDoctype = source.prefix(2048).range(of: "<!doctype html", options: .caseInsensitive) != nil
        let origin = snapshotLocation.map { " · " + HTMLText.escape(HTMLText.clip($0, 120)) } ?? ""
        let banner = "<div class=\"dikiz-mhtml-banner\">\(HTMLText.escape(MDStrings.text(.webArchive, language: language)))\(origin) · \(HTMLText.escape(MDStrings.text(.scriptsRemoved, language: language)))</div>"
        // The page is light; the info banner is opaque so the archived page's own background cannot show through.
        let bannerCSS = ".dikiz-mhtml-banner{font:12px -apple-system,sans-serif;color:#1f2328;background:#e0efff;border:.5px solid #b3daff;border-radius:8px;padding:4px 10px;margin:8px 8px 4px}"
        let page = """
        \(hasDoctype ? "<!DOCTYPE html>\n" : "")<html\(htmlAttributes)><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(MarkdownPage.csp)">
        <title>\(HTMLText.escape(title ?? "MHTML"))</title><style>html{color-scheme:light}\(bannerCSS)</style></head><body\(bodyAttributes)>
        \(banner)
        \(sanitized)
        </body></html>
        """
        return (page, title)
    }

    final class Box { var value: Int; init(_ v: Int) { value = v } }

    static func extractTitle(_ html: String) -> String? {
        guard let open = html.range(of: "<title", options: .caseInsensitive),
              let gt = html[open.upperBound...].firstIndex(of: ">"),
              let close = html.range(of: "</title", options: .caseInsensitive, range: gt..<html.endIndex) else { return nil }
        let t = HTMLText.collapseWhitespace(HTMLSanitizer.decodeEntities(String(html[html.index(after: gt)..<close.lowerBound])))
        return t.isEmpty ? nil : HTMLText.clip(t, 300)
    }

    /// Visible text of the root page (thumbnails): title excluded, scripts/styles dropped.
    public func firstText(maxCharacters: Int = 600) -> String {
        guard let root else { return "" }
        return HTMLPlainText.extract(root.text, maxCharacters: maxCharacters)
    }
}

/// Visible text of an HTML document (scripts, styles, head and comments removed).
public enum HTMLPlainText {
    static let blockTags: Set<String> = ["p", "div", "br", "li", "h1", "h2", "h3", "h4", "h5", "h6", "tr", "section", "article", "header", "footer", "blockquote", "pre", "table", "ul", "ol", "dd", "dt"]
    static let skip: Set<String> = ["script", "style", "title", "head", "noscript", "template", "svg", "nav"]

    public static func extract(_ html: String, maxCharacters: Int) -> String {
        let b = Array(html.utf8.prefix(4 * 1024 * 1024))
        var out = [UInt8]()
        var i = 0
        var skipUntil: String?
        while i < b.count && out.count < maxCharacters * 4 {
            if b[i] == 60 {
                if HTMLSanitizer.hasPrefix(b, i, "<!--") {
                    i = HTMLSanitizer.find(b, from: i + 4, "-->").map { $0 + 3 } ?? b.count
                    continue
                }
                var j = i + 1
                let isEnd = j < b.count && b[j] == 47
                if isEnd { j += 1 }
                let ns = j
                while j < b.count, HTMLSanitizer.isNameChar(b[j]) { j += 1 }
                let name = String(decoding: b[ns..<j], as: UTF8.self).lowercased()
                let gt = HTMLSanitizer.find(b, from: j, ">") ?? b.count
                i = gt + 1
                if let s = skipUntil {
                    if isEnd && name == s { skipUntil = nil }
                    continue
                }
                if !isEnd && skip.contains(name) { skipUntil = name; continue }
                if blockTags.contains(name) { out.append(10) }
                continue
            }
            if skipUntil == nil { out.append(b[i]) }
            i += 1
        }
        let text = HTMLSanitizer.decodeEntities(String(decoding: out, as: UTF8.self))
        let lines = text.split(separator: "\n").map { HTMLText.collapseWhitespace(String($0)) }.filter { !$0.isEmpty }
        return HTMLText.clip(lines.joined(separator: "\n"), maxCharacters)
    }
}
