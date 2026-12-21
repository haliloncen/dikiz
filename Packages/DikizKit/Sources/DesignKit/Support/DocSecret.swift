import Foundation
import SecretSniff

/// Key-material check for text taken out of documents. On a match the caller shows
/// no text and no image of the file and draws no thumbnail.
public enum DocSecret {
    public static var notice: String { L10n.t("Secret key material: content is not shown.") }

    /// Checks all of `text`, however long. `SecretSniff.check` may read only its first
    /// `sniffBytes`, so longer text is also passed in overlapping windows.
    public static func isSecret(fileName: String, text: String) -> Bool {
        let bytes = Data(text.utf8)
        if SecretSniff.check(fileName: fileName, prefix: bytes).isSecret { return true }
        let window = SecretSniff.sniffBytes, overlap = 512
        var start = window - overlap
        while start + overlap < bytes.count {
            let part = bytes.subdata(in: start..<min(bytes.count, start + window))
            if SecretSniff.check(fileName: fileName, prefix: part).isSecret { return true }
            start += window - overlap
        }
        return hasCollapsedKey(bytes)
    }

    /// Documents lose line breaks (HTML and ODF collapse white space), so a key block can arrive
    /// on one line, where rules for key *files* do not look: "BEGIN … PRIVATE KEY" followed within
    /// a few hundred bytes by a long base64 run.
    static func hasCollapsedKey(_ data: Data) -> Bool {
        let b = [UInt8](data)
        let label = Array("PRIVATE KEY".utf8), begin = Array("BEGIN ".utf8)
        var from = 0
        while let at = b.byteIndex(of: label, from: from) {
            from = at + label.count
            guard b.byteIndex(of: begin, from: at - 48, limit: at) != nil else { continue }
            var run = 0
            for c in b[from..<min(b.count, from + 400)] {
                let base64 = (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 43 || c == 47 || c == 61
                run = base64 ? run + 1 : 0
                if run >= 16 { return true }
            }
        }
        return false
    }
}
