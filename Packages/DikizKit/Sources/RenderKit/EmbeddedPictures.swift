import Core
import CoreGraphics
import Foundation
import ImageIO

/// Checks the `data:` pictures inside an SVG or a web page before CoreSVG or WebKit sees them: those decode every
/// picture at its full size. A picture that does not fit is replaced by a smaller version of it, or else by a
/// grey one of the same shape. All pictures of a document share one budget.
public struct EmbeddedPictures {
    /// Decoded bytes left for the document.
    private(set) var bytes: Int
    private let maxPictureBytes: Int
    /// Source pixels that may still be read for smaller versions, and how many of those may be made.
    private var work: Int
    private var reductions: Int
    /// Pictures replaced by a grey one.
    public private(set) var omitted = 0
    public private(set) var reduced = 0

    static let reducedSide = 2048
    /// An SVG may hold an SVG that holds a picture.
    static let maxNesting = 3

    public init(bytes: Int, maxPictureBytes: Int = Limits.pictureMaxBytes, reductions: Int = 16, work: Int = 200_000_000) {
        self.bytes = bytes; self.maxPictureBytes = maxPictureBytes; self.reductions = reductions; self.work = work
    }

    /// The document with the pictures that fit. nil for an SVG that writes its pictures in a way we cannot replace
    /// (entities, character references) and that do not fit.
    public mutating func limitSVG(_ svg: Data) -> Data? { limitSVG(svg, depth: 0) }

    private mutating func limitSVG(_ svg: Data, depth: Int) -> Data? {
        guard Self.spellsOutLetters(svg) else { return limit(svg, depth: depth) }
        // The XML parser knows the real values.
        let reader = AttributeReader()
        let parser = XMLParser(data: svg)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        _ = parser.parse()
        var check = self
        check.reductions = 0
        for value in reader.values { _ = check.limit(Data("\"\(value)\"".utf8), depth: depth) }
        guard check.omitted == omitted else { return nil }
        bytes = check.bytes
        return svg
    }

    /// HTML (escaped attribute values) or CSS.
    public mutating func limitHTML(_ html: String) -> String {
        let data = Data(html.utf8)
        let before = omitted + reduced
        let out = limit(data, depth: 0)
        return omitted + reduced == before ? html : String(decoding: out, as: UTF8.self)
    }

    private mutating func limit(_ document: Data, depth: Int) -> Data {
        var changes: [(Range<Int>, Data)] = []
        document.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            var at = 0
            while let start = Self.nextDataURL(b, from: at) {
                let end = Self.end(of: start, in: b)
                at = max(end, start + 5)
                guard let comma = b[start..<end].firstIndex(of: UInt8(ascii: ",")) else { continue }
                let head = String(decoding: b[start..<comma], as: UTF8.self).lowercased()
                let content = Self.content(b[(comma + 1)..<end], base64: head.contains(";base64") || head.contains("; base64"))
                if let new = autoreleasepool(invoking: { replacement(for: content, depth: depth) }) { changes.append((start..<end, new)) }
            }
        }
        guard !changes.isEmpty else { return document }
        var out = Data()
        var from = 0
        for (range, new) in changes {
            out.append(document[(document.startIndex + from)..<(document.startIndex + range.lowerBound)])
            out.append(new)
            from = range.upperBound
        }
        out.append(document[(document.startIndex + from)...])
        return out
    }

    /// The `data:` URL to use instead; nil when the picture stays as it is (or is none).
    private mutating func replacement(for content: Data, depth: Int) -> Data? {
        guard let picture = try? SourcePicture.read(content) else {
            guard content.prefix(4096).range(of: Data("<svg".utf8)) != nil || content.prefix(4096).range(of: Data(":svg".utf8)) != nil else { return nil }
            guard depth < Self.maxNesting else { omitted += 1; return Self.url(Self.grey(1, 1), "image/png") }
            let before = omitted + reduced
            guard let svg = limitSVG(content, depth: depth + 1) else { omitted += 1; return Self.url(Self.grey(1, 1), "image/png") }
            return omitted + reduced == before ? nil : Self.url(svg, "image/svg+xml")
        }
        let need = picture.decodedBytes
        if need <= min(bytes, maxPictureBytes), picture.fits(maxPixels: Limits.streamedPictureMaxPixels, maxBytes: maxPictureBytes) {
            bytes -= need
            return nil
        }
        let cost = PictureBudget.work(of: picture)
        if reductions > 0, cost <= work, picture.layout == .streamed, max(picture.width, picture.height) > Self.reducedSide {
            reductions -= 1
            work -= cost
            if let small = picture.thumbnail(maxPixel: Self.reducedSide), let data = Self.encode(small) {
                reduced += 1
                return Self.url(data.0, data.1)
            }
        }
        omitted += 1
        return Self.url(Self.grey(picture.width, picture.height), "image/png")
    }

    // MARK: Pictures

    private static func url(_ data: Data, _ type: String) -> Data { Data("data:\(type);base64,".utf8) + data.base64EncodedData() }

    private static func encode(_ image: CGImage) -> (Data, String)? {
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let out = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(out, (opaque ? "public.jpeg" : "public.png") as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(to) ? (out as Data, opaque ? "image/jpeg" : "image/png") : nil
    }

    /// A small grey picture with the proportions of the one it stands for, so the layout stays.
    static func grey(_ width: Int, _ height: Int) -> Data {
        let scale = min(1, 64 / Double(max(width, height)))
        let w = max(1, Int(Double(width) * scale)), h = max(1, Int(Double(height) * scale))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return Data() }
        context.setFillColor(CGColor(gray: 0.88, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage().flatMap(encode)?.0 ?? Data()
    }

    // MARK: Text

    /// Offset of the next `data:`, in any case.
    private static func nextDataURL(_ b: UnsafeRawBufferPointer, from: Int) -> Int? {
        var i = from + 4
        while i < b.count, let hit = memchr(b.baseAddress! + i, 0x3A, b.count - i) {
            let colon = b.baseAddress!.distance(to: UnsafeRawPointer(hit))
            if b[colon - 4] | 0x20 == 0x64, b[colon - 3] | 0x20 == 0x61, b[colon - 2] | 0x20 == 0x74, b[colon - 1] | 0x20 == 0x61 { return colon - 4 }
            i = colon + 1
        }
        return nil
    }

    private static let quoteReferences = ["&quot;", "&#34;", "&#39;", "&apos;"].map { Array($0.utf8) }

    /// Where the URL that starts at `start` ends: at the quote or bracket that was opened before it.
    private static func end(of start: Int, in b: UnsafeRawBufferPointer) -> Int {
        var before = start - 1
        while before >= 0, isSpace(b[before]) { before -= 1 }
        func find(_ byte: UInt8) -> Int { b[start...].firstIndex(of: byte) ?? b.count }
        if before >= 0 {
            switch b[before] {
            case 0x22, 0x27: return find(b[before])
            case 0x28: return find(0x29)
            case 0x3B:
                for reference in quoteReferences where before + 1 >= reference.count && b[(before + 1 - reference.count)...before].elementsEqual(reference) {
                    var i = start
                    while i < b.count, let hit = memchr(b.baseAddress! + i, 0x26, b.count - i) {
                        i = b.baseAddress!.distance(to: UnsafeRawPointer(hit))
                        if b[i...].starts(with: reference) { return i }
                        i += 1
                    }
                    return b.count
                }
            default: break
            }
        }
        return b[start...].firstIndex { isSpace($0) || [0x22, 0x27, 0x28, 0x29, 0x3C, 0x3E].contains($0) } ?? b.count
    }

    private static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || (c >= 0x09 && c <= 0x0D) }

    /// The bytes of a URL's content: references and percent escapes resolved, base64 decoded as browsers do
    /// (white space and missing padding are fine).
    static func content(_ slice: Slice<UnsafeRawBufferPointer>, base64: Bool) -> Data {
        var text = [UInt8](slice)
        if text.contains(0x26) { text = resolved(text) }
        if text.contains(0x25) { text = unescaped(text) }
        guard base64 else { return Data(text) }
        if let data = Data(base64Encoded: Data(text), options: .ignoreUnknownCharacters) { return data }
        var out: [UInt8] = []
        out.reserveCapacity(text.count / 4 * 3 + 3)
        var group: UInt32 = 0, count = 0
        for c in text {
            let v: UInt32
            switch c {
            case 0x41...0x5A: v = UInt32(c) - 0x41
            case 0x61...0x7A: v = UInt32(c) - 0x61 + 26
            case 0x30...0x39: v = UInt32(c) - 0x30 + 52
            case 0x2B, 0x2D: v = 62
            case 0x2F, 0x5F: v = 63
            default: continue
            }
            group = group << 6 | v
            count += 1
            if count == 4 {
                out.append(UInt8(truncatingIfNeeded: group >> 16)); out.append(UInt8(truncatingIfNeeded: group >> 8)); out.append(UInt8(truncatingIfNeeded: group))
                group = 0; count = 0
            }
        }
        if count >= 2 { out.append(UInt8(truncatingIfNeeded: (group << UInt32(6 * (4 - count))) >> 16)) }
        if count == 3 { out.append(UInt8(truncatingIfNeeded: (group << 6) >> 8)) }
        return Data(out)
    }

    private static func unescaped(_ text: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(text.count)
        var i = 0
        while i < text.count {
            if text[i] == 0x25, i + 2 < text.count, let high = hex(text[i + 1]), let low = hex(text[i + 2]) {
                out.append(high << 4 | low)
                i += 3
            } else {
                out.append(text[i])
                i += 1
            }
        }
        return out
    }

    private static func hex(_ c: UInt8) -> UInt8? {
        switch c {
        case 0x30...0x39: return c - 0x30
        case 0x41...0x46: return c - 0x41 + 10
        case 0x61...0x66: return c - 0x61 + 10
        default: return nil
        }
    }

    /// `&lt;`, `&#10;`, `&#xA;` ...; unknown names stay.
    private static func resolved(_ text: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(text.count)
        var i = 0
        while i < text.count {
            if text[i] == 0x26, let (value, end) = reference(text, at: i) {
                out.append(contentsOf: Array(String(Character(value)).utf8))
                i = end
            } else {
                out.append(text[i])
                i += 1
            }
        }
        return out
    }

    private static let names: [String: Unicode.Scalar] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'"]

    /// The character reference at `i` and the offset after it.
    private static func reference<Bytes: RandomAccessCollection>(_ b: Bytes, at i: Int) -> (Unicode.Scalar, Int)? where Bytes.Element == UInt8, Bytes.Index == Int {
        guard let end = b[i..<min(i + 12, b.endIndex)].firstIndex(of: 0x3B) else { return nil }
        let name = String(decoding: b[(i + 1)..<end], as: UTF8.self)
        guard name.hasPrefix("#") else { return names[name].map { ($0, end + 1) } }
        let digits = name.dropFirst()
        let code = digits.first == "x" || digits.first == "X" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
        return code.flatMap(Unicode.Scalar.init).map { ($0, end + 1) }
    }

    /// True when the text declares entities or writes letters or a colon as character references: then a `data:`
    /// URL may be there without being readable as one.
    static func spellsOutLetters(_ data: Data) -> Bool {
        data.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> Bool in
            if data.prefix(256 * 1024).range(of: Data("<!ENTITY".utf8)) != nil { return true }
            var i = 0
            while i < b.count, let hit = memchr(b.baseAddress! + i, 0x26, b.count - i) {
                i = b.baseAddress!.distance(to: UnsafeRawPointer(hit))
                if i + 1 < b.count, b[i + 1] == 0x23, let (value, _) = reference(b, at: i), "dataDATA:".unicodeScalars.contains(value) { return true }
                i += 1
            }
            return false
        }
    }

    /// Attribute values with a `data:` URL, and style sheets with one.
    private final class AttributeReader: NSObject, XMLParserDelegate {
        var values: [String] = []
        private var style: String?

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            for value in attributes.values { keep(value) }
            if name == "style" || name.hasSuffix(":style") { style = "" }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { style?.append(string) }

        func parser(_ parser: XMLParser, foundCDATA block: Data) { style?.append(String(decoding: block, as: UTF8.self)) }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard let style, name == "style" || name.hasSuffix(":style") else { return }
            keep(style)
            self.style = nil
        }

        private func keep(_ value: String) { if value.range(of: "data:", options: .caseInsensitive) != nil { values.append(value) } }
    }
}
