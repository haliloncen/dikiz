import Core
import Foundation
import TextCore

/// Decoded text as PlainPreview shows it.
struct PlainText: Equatable {
    var text: String
    var encodingName: String
    var lineEnding: LineEnding
    var truncated: Bool
    var totalBytes: Int64
    /// Bytes of the file behind `text` (the band reports these, not the length of the decoded or
    /// masked text).
    var readBytes: Int64
    /// Binary data starts right after `readBytes` (self-extracting installers).
    var binaryFollows = false
}

/// Text versus binary and decoding for the catch-all (on top of TextCore).
///
/// TextCore's order is kept (BOM, xattr, NUL = binary unless UTF-16, strict UTF-8, CP1254,
/// CP1252, MacRoman). Two additions for files nobody else claims:
/// - control-character check: a prefix without NUL but full of C0 control bytes is binary
///   (the single-byte fallbacks would otherwise decode any byte soup as "text");
/// - `.nfo`/`.diz` (scene/BBS info files): CP437 (DOS box drawing) before the Windows code pages.
enum TextSniffer {
    /// Prefix read to decide text versus binary (also the hex dump size).
    static let sniffBytes = HexDump.maxBytes

    static func looksBinary(_ data: Data) -> Bool {
        if data.isEmpty { return false }
        if TextDecoding.looksBinary(data) { return true }
        let head = data.prefix(Limits.binarySniffBytes)
        if head.contains(0) { return false } // UTF-16/32 text (TextDecoding decided it is text)
        return head.withUnsafeBytes { isControlHeavy($0[...]) }
    }

    /// C0 control bytes (NUL included) that text does not contain: all but tab, LF, FF, CR and ESC
    /// (ANSI colours in logs).
    static func isBinaryByte(_ b: UInt8) -> Bool {
        guard b < 0x20 || b == 0x7F else { return false }
        switch b {
        case 9, 10, 12, 13, 27: return false
        default: return true
        }
    }

    /// More than 5 % control bytes. Random or compressed data has about 11 %.
    static func isControlHeavy(_ bytes: Slice<UnsafeRawBufferPointer>) -> Bool {
        var control = 0
        for b in bytes where isBinaryByte(b) { control += 1 }
        return control * 20 > bytes.count
    }

    static let blockBytes = 4096

    /// Where binary data starts behind a text part (a self-extracting installer: shell text, then an
    /// archive), or nil when all of `data` is text. 0 = no text part. Works in 4 KB blocks so a
    /// stray control byte does not cut a log; the cut is at the last line break before the first
    /// control byte. Beyond the first 64 KB only blocks with a NUL are looked at (fast, and 4 KB of
    /// compressed data practically always has one).
    static func binaryStart(_ data: Data) -> Int? {
        let head = data.prefix(Limits.binarySniffBytes)
        if hasBOM(data) || (head.contains(0) && !TextDecoding.looksBinary(data)) { return nil } // UTF-16/32
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int? in
            guard let base = raw.baseAddress else { return nil }
            let n = raw.count
            let blocks = max(1, n / blockBytes) // the last block takes the remainder
            var block = 0
            while block < blocks {
                let from = block * blockBytes
                if from >= sniffBytes { // jump to the block with the next NUL
                    guard let nul = memchr(base + from, 0, n - from) else { return nil }
                    block = min((UnsafeRawPointer(nul) - base) / blockBytes, blocks - 1)
                }
                let start = block * blockBytes
                let end = block == blocks - 1 ? n : start + blockBytes
                if isControlHeavy(raw[start..<end]) {
                    var first = max(0, start - blockBytes)
                    while first < end, !isBinaryByte(raw[first]) { first += 1 }
                    var cut = first
                    while cut > 0, raw[cut - 1] != 10, raw[cut - 1] != 13 { cut -= 1 }
                    return cut > 0 ? cut : first
                }
                block += 1
            }
            return nil
        }
    }

    static let dosLatinUS = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)))

    static func prefersDOS(_ fileName: String) -> Bool {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return ext == "nfo" || ext == "diz"
    }

    /// Decodes for display; nil = binary.
    static func decode(_ data: Data, fileName: String, truncated: Bool, totalBytes: Int64,
                       xattrEncoding: String.Encoding? = nil) -> PlainText? {
        if looksBinary(data) { return nil }
        let data = truncated ? trimPartialUTF16(data) : data
        if prefersDOS(fileName), xattrEncoding == nil, !hasBOM(data), !looksTurkishCodePage(data) {
            var utf8 = data
            if truncated { utf8 = trimPartialUTF8(data) }
            if String(data: utf8, encoding: .utf8) == nil, let s = String(data: data, encoding: dosLatinUS) {
                return PlainText(text: s, encodingName: "DOS (CP437)", lineEnding: TextDecoding.lineEnding(of: s),
                                 truncated: truncated, totalBytes: totalBytes, readBytes: Int64(data.count))
            }
        }
        guard let d = TextDecoding.decode(data, truncated: truncated, totalBytes: totalBytes, xattrEncoding: xattrEncoding) else { return nil }
        return PlainText(text: d.text, encodingName: d.encodingName, lineEnding: d.lineEnding,
                         truncated: d.truncated, totalBytes: d.totalBytes, readBytes: Int64(data.count))
    }

    /// Windows-1254 letters (ç ğ ı ö ş ü Ç Ğ İ Ö Ş Ü).
    static let turkishCP1254: Set<UInt8> = [0xE7, 0xF0, 0xFD, 0xF6, 0xFE, 0xFC, 0xC7, 0xD0, 0xDD, 0xD6, 0xDE, 0xDC]

    /// A `.nfo` written in Turkish (CP1254) rather than DOS art: its high bytes sit next to
    /// ASCII letters (inside words), while CP437 box drawing (0xB0-0xDF) comes in runs.
    static func looksTurkishCodePage(_ data: Data) -> Bool {
        let b = [UInt8](data.prefix(256 * 1024))
        func letter(_ i: Int) -> Bool { i >= 0 && i < b.count && ((b[i] | 0x20) >= 97 && (b[i] | 0x20) <= 122) }
        var turkish = 0, art = 0
        for i in b.indices where b[i] >= 0x80 {
            if turkishCP1254.contains(b[i]) && (letter(i - 1) || letter(i + 1)) { turkish += 1 }
            else if b[i] >= 0xB0 && b[i] <= 0xDF || b[i] == 0xFE { art += 1 }
        }
        return turkish > art
    }

    static func hasBOM(_ data: Data) -> Bool {
        let b = [UInt8](data.prefix(3))
        if b.count >= 3, b[0] == 0xEF, b[1] == 0xBB, b[2] == 0xBF { return true }
        if b.count >= 2, (b[0] == 0xFF && b[1] == 0xFE) || (b[0] == 0xFE && b[1] == 0xFF) { return true }
        return false
    }

    /// Drops half a character that the read limit left at the end of UTF-16 text: an odd byte, or the
    /// first half of a surrogate pair. With it the strict decoder rejects the whole text.
    static func trimPartialUTF16(_ data: Data) -> Data {
        let start = [UInt8](data.prefix(512))
        let bigEndian: Bool
        if start.starts(with: [0xFF, 0xFE]) { bigEndian = false }
        else if start.starts(with: [0xFE, 0xFF]) { bigEndian = true }
        else if start.contains(0) { // no BOM, but text: ASCII characters have their NUL first (BE) or second (LE)
            let even = stride(from: 0, to: start.count, by: 2).lazy.filter { start[$0] == 0 }.count
            bigEndian = even * 2 > start.lazy.filter { $0 == 0 }.count
        } else { return data }
        var count = data.count & ~1
        guard count >= 2 else { return data }
        let high = data[data.startIndex + count - (bigEndian ? 2 : 1)]
        if (0xD8...0xDB).contains(high) { count -= 2 }
        return data.prefix(count)
    }

    /// Drops a UTF-8 sequence cut by the read limit (at most 3 trailing bytes).
    static func trimPartialUTF8(_ data: Data) -> Data {
        for cut in 0...3 where data.count >= cut {
            let candidate = data.dropLast(cut)
            if String(data: candidate, encoding: .utf8) != nil { return Data(candidate) }
        }
        return data
    }

    /// Folds lines longer than `width` characters into several display lines (
    /// "~5,000 üstü görüntüde katlanır"; a single multi-megabyte line stalls TextKit).
    /// Returns nil when no line is that long.
    static func foldLongLines(_ text: String, width: Int = Limits.longLineFold) -> String? {
        var longest = 0, current = 0
        for u in text.utf16 {
            if u == 10 || u == 13 { current = 0 } else { current += 1; if current > longest { longest = current } }
        }
        guard longest > width else { return nil }
        var out = ""
        out.reserveCapacity(text.utf16.count + text.utf16.count / width + 16)
        var run = 0
        for ch in text {
            if ch == "\n" || ch == "\r" || ch == "\r\n" { run = 0; out.append(ch); continue }
            if run >= width { out.append("\n"); run = 0 }
            out.append(ch)
            run += 1
        }
        return out
    }

    /// Longest line in UTF-16 units (colour is skipped above `Limits.longLineNoColour`).
    static func longestLine(_ text: String) -> Int {
        var longest = 0, current = 0
        for u in text.utf16 {
            if u == 10 || u == 13 { current = 0 } else { current += 1; if current > longest { longest = current } }
        }
        return longest
    }
}
