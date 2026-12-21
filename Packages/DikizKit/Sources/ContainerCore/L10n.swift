import Core
import Foundation

/// User-visible strings of ContainerCore: English text as the key, the translations in
/// `Resources/l10n/<language>.strings` (`StringTable`, Core). The language follows the user's
/// preferred languages (`UILanguage`); tests pin one.
public enum L10n {
    /// Tests pin the language ("en", "tr", any of `AppLanguages.all`) and the time zone for golden output.
    nonisolated(unsafe) public static var languageOverride: String?
    nonisolated(unsafe) public static var timeZoneOverride: TimeZone?

    static let table = StringTable(module: "ContainerCore", bundle: .module)

    public static var language: String { UILanguage.current(forced: languageOverride) }
    public static var isTurkish: Bool { language == "tr" }
    /// Numbers in the shown language's style (English: en_US_POSIX, as the golden files were made).
    static var locale: Locale { language == "en" ? Locale(identifier: "en_US_POSIX") : UILanguage.locale(language) }
    static var decimalSeparator: String { locale.decimalSeparator ?? "." }

    public static func t(_ en: String) -> String { table.text(en, language: language) }

    public static func f(_ en: String, _ args: CVarArg...) -> String {
        String(format: t(en), locale: locale, arguments: args)
    }

    /// A plural key ("%d files") for `count`, in the language's own plural form.
    public static func n(_ count: Int, _ key: String) -> String {
        String(format: table.pluralForm(key, count: count, language: language), locale: locale, count)
    }

    /// Decimal units like Finder (1 KB = 1000 B), one decimal, locale decimal separator.
    public static func bytes(_ n: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB", "EB"]
        if n < 1000 { return "\(n) B" }
        var v = Double(n)
        var u = 0
        while v >= 999.95 && u < units.count - 1 { v /= 1000; u += 1 }
        var s = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), v)
        if s.hasSuffix(".0") { s.removeLast(2) }
        s = s.replacingOccurrences(of: ".", with: decimalSeparator)
        return "\(s) \(units[u])"
    }

    public static func ratio(_ r: Double) -> String {
        if r >= 1e15 { return "> 10^15:1" }                       // sizes from a header can be any 64-bit number
        if r >= 100 { return "\(Int(r.rounded())):1" }
        var s = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), r)
        s = s.replacingOccurrences(of: ".", with: decimalSeparator)
        return s + ":1"
    }

    /// Space saved as a percentage ("72%").
    public static func saved(size: UInt64, packed: UInt64) -> String? {
        guard size > 0, packed < size else { return nil }
        let pct = (1 - Double(packed) / Double(size)) * 100
        let f = NumberFormatter()
        f.numberStyle = .percent
        f.maximumFractionDigits = 0
        f.locale = locale
        return f.string(from: NSNumber(value: pct.rounded() / 100)) ?? "\(Int(pct.rounded()))%"
    }

    public static func date(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZoneOverride ?? .current
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: d)
    }

    /// Reader errors in words for bands and cards (the detail in brackets stays technical).
    static func error(_ e: Error) -> String {
        switch e {
        case ContainerError.truncated, ZipArchive.ZipError.truncated: return t("the data ends early")
        case ContainerError.corrupt(let s), ZipArchive.ZipError.corrupt(let s): return f("damaged data (%@)", s)
        case ContainerError.unsupported(let s): return f("not supported (%@)", s)
        case ZipArchive.ZipError.unsupportedMethod(let m): return f("not supported (%@)", "zip method \(m)")
        case ContainerError.encrypted, ZipArchive.ZipError.encrypted: return t("password protected")
        case ContainerError.tooLarge, ZipArchive.ZipError.tooLarge, ZipArchive.ZipError.suspiciousRatio: return t("too large")
        case ContainerError.budgetExceeded: return t("stopped within the time budget")
        case ContainerError.notFound: return t("entry not found")
        default: return t("the file cannot be read")
        }
    }

}
