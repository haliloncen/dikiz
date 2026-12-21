import Foundation

/// `hexdump -C` style text: offset, 16 bytes in two groups of 8, printable ASCII column.
///
///     00000000  cf fa ed fe 0c 00 00 01  00 00 00 00 02 00 00 00  |................|
public enum HexDump {
    /// The catch-all shows at most this much of a binary (plan: "hex dump for binaries (first 64 KB)").
    public static let maxBytes = 64 * 1024
    static let bytesPerLine = 16
    static let digits: [UInt8] = Array("0123456789abcdef".utf8)

    /// "•" in UTF-8: a hidden byte (`••` in the hex column, `•` in the ASCII column).
    static let dot: [UInt8] = [0xE2, 0x80, 0xA2]

    /// Formats at most `maxBytes` of `data`. Every line ends with "\n". Bytes in `hidden`
    /// (`TextMasking.hexMask`: a credential in the ASCII text) are shown as dots in both columns.
    public static func format(_ data: Data, maxBytes: Int = HexDump.maxBytes, hidden: [Range<Int>] = []) -> String {
        let bytes = [UInt8](data.prefix(maxBytes))
        guard !bytes.isEmpty else { return "" }
        var isHidden = [Bool](repeating: false, count: hidden.isEmpty ? 0 : bytes.count)
        for r in hidden { for k in r where k >= 0 && k < bytes.count { isHidden[k] = true } }
        let lineCount = (bytes.count + bytesPerLine - 1) / bytesPerLine
        var out = [UInt8]()
        out.reserveCapacity(lineCount * 78)
        var line = 0
        while line < lineCount {
            let start = line * bytesPerLine
            let end = min(start + bytesPerLine, bytes.count)
            // Offset, 8 hex digits.
            var offset = start
            var offsetDigits = [UInt8](repeating: 48, count: 8)
            var k = 7
            while k >= 0 { offsetDigits[k] = digits[offset & 0xF]; offset >>= 4; k -= 1 }
            out.append(contentsOf: offsetDigits)
            out.append(32); out.append(32)
            for i in 0..<bytesPerLine {
                if i == 8 { out.append(32) }
                if start + i < end, !isHidden.isEmpty, isHidden[start + i] {
                    out.append(contentsOf: dot); out.append(contentsOf: dot)
                } else if start + i < end {
                    let v = bytes[start + i]
                    out.append(digits[Int(v >> 4)]); out.append(digits[Int(v & 0xF)])
                } else {
                    out.append(32); out.append(32)
                }
                out.append(32)
            }
            out.append(32)
            out.append(124) // |
            for i in start..<end {
                if !isHidden.isEmpty, isHidden[i] { out.append(contentsOf: dot); continue }
                let v = bytes[i]
                out.append((v >= 0x20 && v < 0x7F) ? v : 46)
            }
            out.append(124)
            out.append(10)
            line += 1
        }
        return String(decoding: out, as: UTF8.self)
    }
}
