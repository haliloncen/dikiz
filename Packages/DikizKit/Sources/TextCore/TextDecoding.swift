import Core
import Foundation

public enum LineEnding: String, Sendable { case lf = "LF", crlf = "CRLF", cr = "CR", mixed = "mixed", none = "none" }

/// Decoded text plus how it was decoded.
public struct DecodedText: Sendable {
    public let text: String
    public let encoding: String.Encoding
    public let encodingName: String
    public let hadBOM: Bool
    public let lineEnding: LineEnding
    /// True when only a prefix of the file was decoded.
    public let truncated: Bool
    public let totalBytes: Int64
    /// True when the text is the END of the file (logs), not its start.
    public let fromEnd: Bool

    public init(text: String, encoding: String.Encoding, encodingName: String, hadBOM: Bool, lineEnding: LineEnding,
                truncated: Bool, totalBytes: Int64, fromEnd: Bool = false) {
        self.text = text; self.encoding = encoding; self.encodingName = encodingName; self.hadBOM = hadBOM
        self.lineEnding = lineEnding; self.truncated = truncated; self.totalBytes = totalBytes; self.fromEnd = fromEnd
    }
}

/// Text detection and decoding. Order:
/// BOM -> `com.apple.TextEncoding` xattr -> NUL in the first 8 KB = binary (unless UTF-16/32
/// pattern) -> strict UTF-8 -> CP1254 (Turkish) -> CP1252 -> MacRoman.
/// CP1254 (Windows Latin 5) also decodes ISO-8859-9 text correctly for every printable letter.
/// Logs are read from the end with `readTail`.
public enum TextDecoding {
    public static let fallbackOrder: [(String.Encoding, String)] = [
        (.utf8, "UTF-8"),
        (.windowsCP1254, "Windows-1254"),
        (.windowsCP1252, "Windows-1252"),
        (.macOSRoman, "MacRoman"),
    ]

    /// True if `data` looks binary: a NUL byte in the first `Limits.binarySniffBytes`,
    /// unless the bytes look like UTF-16/UTF-32 text.
    public static func looksBinary(_ data: Data) -> Bool {
        let head = data.prefix(Limits.binarySniffBytes)
        if bom(in: head) != nil { return false }
        guard head.contains(0) else { return false }
        return utf16Pattern(head) == nil
    }

    /// Decodes in the documented order. Returns nil for binary data.
    public static func decode(_ data: Data, truncated: Bool = false, totalBytes: Int64? = nil,
                              xattrEncoding: String.Encoding? = nil) -> DecodedText? {
        let total = totalBytes ?? Int64(data.count)
        if let (enc, name, skip) = bom(in: data) {
            var body = data.dropFirst(skip)
            if enc == .utf16LittleEndian || enc == .utf16BigEndian, body.count % 2 == 1 { body = body.dropLast() }
            if enc == .utf32LittleEndian || enc == .utf32BigEndian, body.count % 4 != 0 { body = body.dropLast(body.count % 4) }
            if enc == .utf8, truncated { body = trimPartialUTF8(Data(body))[...] }
            if let s = String(data: body, encoding: enc) {
                return DecodedText(text: s, encoding: enc, encodingName: name, hadBOM: true,
                                   lineEnding: lineEnding(of: s), truncated: truncated, totalBytes: total)
            }
        }
        if let enc = xattrEncoding, let s = String(data: data, encoding: enc) {
            return DecodedText(text: s, encoding: enc, encodingName: "xattr", hadBOM: false,
                               lineEnding: lineEnding(of: s), truncated: truncated, totalBytes: total)
        }
        if looksBinary(data) { return nil }
        if data.prefix(Limits.binarySniffBytes).contains(0), let enc = utf16Pattern(data),
           let s = String(data: data.count % 2 == 1 ? data.dropLast() : data, encoding: enc) {
            return DecodedText(text: s, encoding: enc, encodingName: enc == .utf16LittleEndian ? "UTF-16LE" : "UTF-16BE",
                               hadBOM: false, lineEnding: lineEnding(of: s), truncated: truncated, totalBytes: total)
        }
        // Strict UTF-8; when truncated, drop a partial trailing sequence first.
        var utf8Data = data
        if truncated { utf8Data = trimPartialUTF8(data) }
        if let s = String(data: utf8Data, encoding: .utf8) {
            return DecodedText(text: s, encoding: .utf8, encodingName: "UTF-8", hadBOM: false,
                               lineEnding: lineEnding(of: s), truncated: truncated, totalBytes: total)
        }
        for (enc, name) in fallbackOrder.dropFirst() {
            if let s = String(data: data, encoding: enc) {
                return DecodedText(text: s, encoding: enc, encodingName: name, hadBOM: false,
                                   lineEnding: lineEnding(of: s), truncated: truncated, totalBytes: total)
            }
        }
        // MacRoman maps every byte, so this is only reached for odd inputs; never give up on text.
        let lossy = String(decoding: data, as: UTF8.self)
        return DecodedText(text: lossy, encoding: .utf8, encodingName: "UTF-8 (lossy)", hadBOM: false,
                           lineEnding: lineEnding(of: lossy), truncated: truncated, totalBytes: total)
    }

    /// Reads at most `maxBytes` from `url` and decodes it.
    public static func read(_ url: URL, maxBytes: Int) throws -> DecodedText? {
        let total = FileReading.size(of: url) ?? 0
        let data = try FileReading.prefix(of: url, maxBytes: maxBytes)
        return decode(data, truncated: Int64(data.count) < total, totalBytes: total, xattrEncoding: xattrEncoding(of: url))
    }

    /// Reads at most `maxBytes` from the END of `url` (logs). When the file is longer, the cut
    /// first line is dropped so the text starts at a line boundary. Binary detection looks at the
    /// first bytes of the file, not of the tail.
    public static func readTail(_ url: URL, maxBytes: Int) throws -> DecodedText? {
        let total = FileReading.size(of: url) ?? 0
        if total <= Int64(maxBytes) { return try read(url, maxBytes: maxBytes) }
        let head = try FileReading.prefix(of: url, maxBytes: Limits.binarySniffBytes)
        if looksBinary(head) { return nil }
        let xattr = xattrEncoding(of: url)
        // Encoding is decided on the head (a BOM lives there); the tail is decoded the same way.
        guard let headDecoded = decode(head, truncated: true, totalBytes: total, xattrEncoding: xattr) else { return nil }
        var tail = try FileReading.suffix(of: url, maxBytes: maxBytes)
        if let nl = tail.firstIndex(of: 0x0A), nl < tail.endIndex - 1 { tail = Data(tail[(nl + 1)...]) }
        var enc = headDecoded.encoding
        if enc == .utf8 { tail = dropLeadingContinuationBytes(tail) }
        if (enc == .utf16LittleEndian || enc == .utf16BigEndian || enc == .utf16), tail.count % 2 == 1 { tail = tail.dropFirst() }
        if enc == .utf16 { enc = headDecoded.encodingName.hasSuffix("BE") ? .utf16BigEndian : .utf16LittleEndian }
        let text = String(data: tail, encoding: enc) ?? String(decoding: tail, as: UTF8.self)
        return DecodedText(text: text, encoding: enc, encodingName: headDecoded.encodingName, hadBOM: headDecoded.hadBOM,
                           lineEnding: lineEnding(of: text), truncated: true, totalBytes: total, fromEnd: true)
    }

    /// Drops UTF-8 continuation bytes (10xxxxxx) at the start of a cut buffer.
    static func dropLeadingContinuationBytes(_ data: Data) -> Data {
        var i = data.startIndex
        var n = 0
        while i < data.endIndex, n < 3, data[i] & 0xC0 == 0x80 { i += 1; n += 1 }
        return Data(data[i...])
    }

    /// `com.apple.TextEncoding` extended attribute ("utf-8;134217984").
    public static func xattrEncoding(of url: URL) -> String.Encoding? {
        let name = "com.apple.TextEncoding"
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard getxattr(url.path, name, &buf, size, 0, 0) == size,
              let value = String(bytes: buf, encoding: .utf8),
              let cfNumber = value.split(separator: ";").last.flatMap({ UInt32($0) }) else { return nil }
        let ns = CFStringConvertEncodingToNSStringEncoding(cfNumber)
        return ns == UInt(kCFStringEncodingInvalidId) ? nil : String.Encoding(rawValue: ns)
    }

    static func bom(in data: Data) -> (String.Encoding, String, Int)? {
        let b = [UInt8](data.prefix(4))
        if b.count >= 3, b[0] == 0xEF, b[1] == 0xBB, b[2] == 0xBF { return (.utf8, "UTF-8 (BOM)", 3) }
        if b.count >= 4, b[0] == 0xFF, b[1] == 0xFE, b[2] == 0, b[3] == 0 { return (.utf32LittleEndian, "UTF-32LE", 4) }
        if b.count >= 4, b[0] == 0, b[1] == 0, b[2] == 0xFE, b[3] == 0xFF { return (.utf32BigEndian, "UTF-32BE", 4) }
        if b.count >= 2, b[0] == 0xFF, b[1] == 0xFE { return (.utf16LittleEndian, "UTF-16LE", 2) }
        if b.count >= 2, b[0] == 0xFE, b[1] == 0xFF { return (.utf16BigEndian, "UTF-16BE", 2) }
        return nil
    }

    /// UTF-16 without BOM: most odd (LE) or even (BE) bytes are zero in ASCII-heavy text.
    static func utf16Pattern(_ data: Data) -> String.Encoding? {
        let b = [UInt8](data.prefix(512))
        guard b.count >= 4 else { return nil }
        var evenZero = 0, oddZero = 0
        for (i, x) in b.enumerated() where x == 0 { if i % 2 == 0 { evenZero += 1 } else { oddZero += 1 } }
        let pairs = b.count / 2
        if oddZero > pairs * 7 / 10 && evenZero < pairs / 10 { return .utf16LittleEndian }
        if evenZero > pairs * 7 / 10 && oddZero < pairs / 10 { return .utf16BigEndian }
        return nil
    }

    /// Drops a UTF-8 sequence cut by the read limit (at most 3 trailing bytes).
    static func trimPartialUTF8(_ data: Data) -> Data {
        for cut in 0...3 where data.count >= cut {
            let candidate = data.dropLast(cut)
            if String(data: candidate, encoding: .utf8) != nil { return Data(candidate) }
        }
        return data
    }

    public static func lineEnding(of text: String) -> LineEnding {
        var crlf = 0, lf = 0, cr = 0
        var prevCR = false
        for u in text.utf8.prefix(64 * 1024) {
            if u == 10 { if prevCR { crlf += 1; cr -= 1 } else { lf += 1 } }
            if u == 13 { cr += 1 }
            prevCR = (u == 13)
        }
        let kinds = [crlf > 0, lf > 0, cr > 0].filter { $0 }.count
        if kinds > 1 { return .mixed }
        if crlf > 0 { return .crlf }
        if lf > 0 { return .lf }
        if cr > 0 { return .cr }
        return .none
    }
}
