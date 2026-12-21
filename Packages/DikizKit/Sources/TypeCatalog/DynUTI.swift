import Foundation

/// Encoder for the dynamic type identifiers macOS gives undeclared filename extensions.
///
/// A file whose extension no app declares gets `dyn.a` + base32("?0=6:1=<ext>"), where the
/// base-32 alphabet is "abcdefghkmnpqrstuvwxyz0123456789", bits are read most-significant
/// first and the last group is zero-padded. ("0=6" is the public.data conformance marker,
/// "1=" the filename-extension tag.) Verified against 35 values on this Mac (TypeCatalogTests).
///
/// Note: `UTType(filenameExtension:)` returns the same long form; the short `dyn.age...`
/// form from `UTType.types(tag:...)` never matches a file.
public enum DynUTI {
    static let alphabet = Array("abcdefghkmnpqrstuvwxyz0123456789")

    /// Long-form dyn identifier for a filename extension (without the leading dot).
    /// Extensions are case-insensitive on macOS: the input is lower-cased first.
    public static func identifier(forFilenameExtension ext: String) -> String {
        let clean = ext.hasPrefix(".") ? String(ext.dropFirst()) : ext
        return "dyn.a" + encode("?0=6:1=" + clean.lowercased())
    }

    /// Custom base-32 of the UTF-8 bytes, MSB first, zero-padded.
    public static func encode(_ string: String) -> String {
        var out = ""
        var buffer: UInt32 = 0
        var bits = 0
        for byte in string.utf8 {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                let index = Int((buffer >> UInt32(bits - 5)) & 0x1F)
                out.append(alphabet[index])
                bits -= 5
            }
            buffer &= (1 << UInt32(bits)) - 1
        }
        if bits > 0 {
            let index = Int((buffer << UInt32(5 - bits)) & 0x1F)
            out.append(alphabet[index])
        }
        return out
    }

    /// Decodes a long-form dyn identifier back to its "?0=6:1=ext" payload (diagnostics only).
    public static func decode(_ identifier: String) -> String? {
        guard identifier.hasPrefix("dyn.a") else { return nil }
        var bytes: [UInt8] = []
        var buffer: UInt32 = 0
        var bits = 0
        for ch in identifier.dropFirst(5) {
            guard let v = alphabet.firstIndex(of: ch) else { return nil }
            buffer = (buffer << 5) | UInt32(v)
            bits += 5
            if bits >= 8 {
                bytes.append(UInt8((buffer >> UInt32(bits - 8)) & 0xFF))
                bits -= 8
                buffer &= (1 << UInt32(bits)) - 1
            }
        }
        return String(bytes: bytes, encoding: .utf8)
    }
}
