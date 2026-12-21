import Core
import Foundation
import SecretSniff

/// User-visible strings of PlainKit: English text as the key, the translations in
/// `Resources/l10n/<language>.strings` (`StringTable`, Core). The language follows the user's
/// preferred languages (`DisplayLanguage`, SecretSniff); tests pin it.
enum PlainStrings {
    static let table = StringTable(module: "PlainKit", bundle: .module)
    static var language: String { DisplayLanguage.current.code }
    static var tr: Bool { language == "tr" }
    static var locale: Locale { UILanguage.locale(language) }

    static func t(_ key: String) -> String { table.text(key, language: language) }
    static func f(_ key: String, _ args: CVarArg...) -> String { String(format: t(key), locale: locale, arguments: args) }

    static var binaryFile: String { t("Binary file") }
    static var emptyFile: String { t("Empty file") }
    static var notRegularFile: String { t("Not a regular file") }
    static var unreadable: String { t("File cannot be read") }
    static var size: String { t("Size") }
    static var kind: String { t("Kind") }
    static var reason: String { t("Reason") }
    static var architecture: String { t("Architecture") }
    static var architectures: String { t("Architectures") }
    static var fileType: String { t("File type") }
    static var minimumOS: String { t("Minimum OS") }
    static var sdk: String { "SDK" }
    static var linkedLibraries: String { t("Linked libraries") }
    static var installName: String { t("Install name") }
    static var rpaths: String { "rpath" }
    static var uuid: String { "UUID" }
    static var signature: String { t("Signature") }
    static var segments: String { t("Segments") }
    static var encrypted: String { t("Encrypted") }
    static var yes: String { t("yes") }
    static var no: String { t("no") }
    static var unsigned: String { t("unsigned") }
    static var adHoc: String { t("ad hoc") }
    static var hardenedRuntime: String { t("hardened runtime") }
    static var team: String { t("team") }
    static var machine: String { t("Machine") }
    static var format: String { t("Format") }
    static var endianness: String { t("Byte order") }
    static var littleEndian: String { t("little-endian") }
    static var bigEndian: String { t("big-endian") }
    static var version: String { t("Version") }
    static var valuesMasked: String { t("values masked") }
    static func andMore(_ n: Int) -> String { f("and %@ more", "\(n)") }

    /// "Showing the first 64 KB of 3.2 MB".
    static func showingFirst(_ shown: Int64, of total: Int64) -> String {
        f("Showing the first %@ of %@", "\(byteString(shown))", "\(byteString(total))")
    }

    /// Second half of the band of a text file with a binary payload.
    static var restIsBinary: String { t("the rest is binary data") }

    /// Byte count in Finder's decimal units, as the Dikiz bar under the preview writes the same file's size: "582 bytes",
    /// "9 KB", "1.5 MB", "5 TB" (`ByteCountFormatter`'s file style with Finder's capital "KB"), in the language of these
    /// strings (stable for golden tests, which pin it).
    static func byteString(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file, spellsOutZero: false).locale(locale)).replacingOccurrences(of: "kB", with: "KB")
    }

    /// The size row: "9 KB (8,714 bytes)"; under 1 KB the size is exact already ("582 bytes").
    static func exactBytes(_ bytes: Int64) -> String {
        guard bytes >= 1000 else { return byteString(bytes) }
        let nf = NumberFormatter()
        nf.locale = locale
        nf.numberStyle = .decimal
        nf.usesGroupingSeparator = true
        let n = nf.string(from: NSNumber(value: bytes)) ?? "\(bytes)"
        return f("%@ (%@ bytes)", "\(byteString(bytes))", "\(n)")
    }
}
