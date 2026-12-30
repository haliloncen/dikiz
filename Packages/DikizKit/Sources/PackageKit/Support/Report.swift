import CoreGraphics
import Foundation

/// What every PackageKit inspector produces: a structured, localised description of a file.
/// The preview renders it as rich text; tests compare `plainText` with golden files.
public struct Report: Equatable {
    public struct Row: Equatable {
        public var key: String
        public var value: String
        public init(_ key: String, _ value: String) { self.key = key; self.value = value }
    }

    public struct Section: Equatable {
        public var title: String
        public var rows: [Row] = []
        /// Monospaced list (file names, libraries, permissions...).
        public var items: [String] = []
        /// Items left out because of the display cap.
        public var moreItems = 0
        /// Monospaced free text (scripts, manifests). Already checked with SecretSniff.
        public var text: String?
        public init(_ title: String, rows: [Row] = [], items: [String] = [], moreItems: Int = 0, text: String? = nil) {
            self.title = title; self.rows = rows; self.items = items; self.moreItems = moreItems; self.text = text
        }
        var isEmpty: Bool { rows.isEmpty && items.isEmpty && text == nil && moreItems == 0 }
    }

    /// Short type label ("macOS installer package").
    public var kind: String
    public var title: String
    /// Never an empty string (it would leave a dangling separator behind `kind`).
    public var subtitle: String? { didSet { if subtitle?.isEmpty == true { subtitle = nil } } }
    public var sections: [Section] = []
    /// Something is wrong or hidden (shown in orange).
    public var warnings: [String] = []
    /// Neutral remarks ("scripts are shown, never run").
    public var notes: [String] = []

    public init(kind: String, title: String, subtitle: String? = nil) {
        self.kind = kind; self.title = title; self.subtitle = subtitle?.isEmpty == true ? nil : subtitle
    }

    /// Says that something was left out or could not be decoded. `reason` is a localised sentence.
    mutating func partial(_ reason: String, detail: String? = nil) {
        let w = "\(L("Content could not be read completely.")) \(reason)" + (detail.map { " (\(Fmt.clean($0, max: 120)))" } ?? "")
        if !warnings.contains(w), warnings.count < 6 { warnings.append(w) }
    }

    /// Adds a section unless it is empty. Last stop before the screen: URL credentials in any
    /// row, item or text are hidden here even when an inspector forgot `Fmt.clean`.
    mutating func add(_ section: Section) {
        guard !section.isEmpty else { return }
        var s = section
        for i in s.rows.indices { s.rows[i].value = Secrets.maskURLs(s.rows[i].value) }
        for i in s.items.indices { s.items[i] = Secrets.maskURLs(s.items[i]) }
        s.text = s.text.map(Secrets.maskURLs)
        sections.append(s)
    }

    /// Deterministic text form (golden tests, accessibility, copy).
    public var plainText: String {
        var out = "# \(title)\n\(kind)"
        if let subtitle { out += " · \(subtitle)" }
        out += "\n"
        for w in warnings { out += "! \(w)\n" }
        for n in notes { out += "i \(n)\n" }
        for s in sections {
            out += "\n== \(s.title) ==\n"
            for r in s.rows { out += "\(r.key): \(r.value)\n" }
            for i in s.items { out += "- \(i)\n" }
            if s.moreItems > 0 { out += "- \(Loc.more(s.moreItems))\n" }
            if let t = s.text { out += "```\n\(t)\(t.hasSuffix("\n") ? "" : "\n")```\n" }
        }
        return out
    }
}

/// Report plus the images shown with it.
public struct Inspection {
    public var report: Report
    /// App/bundle icon (header).
    public var icon: CGImage?
    /// Large image above the report (VM screenshot, rendered Wallet pass).
    public var hero: CGImage?
    public init(report: Report, icon: CGImage? = nil, hero: CGImage? = nil) {
        self.report = report; self.icon = icon; self.hero = hero
    }
}

/// Caps that keep previews fast on huge inputs. A report that hits one says so (`Report.partial`,
/// "at least …"). Variables only so that tests can lower them.
enum Caps {
    static let listItems = 400          // items shown per list
    static let textBytes = 16 * 1024    // script/manifest text shown
    static var parseSeconds: TimeInterval = 2.5
    static var bomItems = 200_000
    static var cpioEntries = 200_000
    static var isoLines = 20_000
    static var ipaExecutableBytes = 96 * 1024 * 1024
    static var bundleFiles = 1_000_000
    static var bundleSeconds: TimeInterval = 1.0
    /// Text decoded from one Android string pool. A manifest is at most 8 MB, a table is only asked
    /// for a label and a few file names.
    static let stringPoolBytes = 16 * 1024 * 1024
    static let resourceTypeChunks = 100_000   // type x configuration; the largest apps have about 20,000
    static let xmlNodes = 500_000             // elements and attributes of a manifest
    static let iconNames = 64                 // icon names an Info.plist may offer
    static let iconCandidates = 32            // pictures tried before an app counts as one without icon
    static let cleanBytes = 64 * 1024         // of a value that is shown in a few hundred characters
}

/// The first `cap` items made ready for display, and how many were left out. For lists that a small
/// file can make long by repeating an item: nothing is done for items that are not shown.
func cappedList<S: Collection>(_ all: S, cap: Int = Caps.listItems, show: (S.Element) -> String) -> (items: [String], more: Int) {
    (all.prefix(cap).map(show), Swift.max(0, all.count - cap))
}

func cappedList(_ all: [String], cap: Int = Caps.listItems) -> (items: [String], more: Int) {
    all.count <= cap ? (all, 0) : (Array(all.prefix(cap)), all.count - cap)
}

enum Fmt {
    static func bytes(_ n: UInt64) -> String {
        if n < 1024 { return "\(n) B" }
        let units = ["KB", "MB", "GB", "TB", "PB"]
        var v = Double(n) / 1024
        var u = 0
        while v >= 1024 && u < units.count - 1 { v /= 1024; u += 1 }
        return String(format: v < 10 ? "%.1f %@" : "%.0f %@", v, units[u])
    }

    static func bytes(_ n: Int) -> String { bytes(UInt64(max(0, n))) }

    /// Size and file count of a folder; "at least …" when counting stopped early.
    static func folder(_ d: (size: UInt64, files: Int, complete: Bool)) -> String {
        (d.complete ? "" : L("at least") + " ") + "\(bytes(d.size)) · \(Loc.n(d.files, "%d files"))"
    }

    static func bytesExact(_ n: UInt64) -> String {
        n < 1024 ? "\(n) B" : "\(bytes(n)) (\(grouped(n)) B)"
    }

    static func grouped(_ n: UInt64) -> String {
        let s = String(n)
        var out = ""
        for (i, c) in s.reversed().enumerated() {
            if i > 0 && i % 3 == 0 { out.append(",") }
            out.append(c)
        }
        return String(out.reversed())
    }

    static let isoDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm 'UTC'"
        return f
    }()

    static func date(_ d: Date) -> String { isoDate.string(from: d) }

    static func hex(_ v: UInt64, width: Int = 8) -> String {
        "0x" + String(String(v, radix: 16)).leftPad(width)
    }

    static func hexBytes(_ d: Data, max: Int = 32) -> String {
        d.prefix(max).map { String(format: "%02x", $0) }.joined()
    }

    static func uuid(_ d: Data) -> String {
        guard d.count == 16 else { return hexBytes(d) }
        let h = d.map { String(format: "%02X", $0) }.joined()
        let c = Array(h)
        return "\(String(c[0..<8]))-\(String(c[8..<12]))-\(String(c[12..<16]))-\(String(c[16..<20]))-\(String(c[20..<32]))"
    }

    /// Trims control characters and very long values (content is untrusted) and hides credentials
    /// in URLs (before cutting: a cut could remove the "@" that marks them).
    static func clean(_ value: String, max: Int = 300) -> String {
        // A list may show the same megabytes of text again and again; its beginning is enough. The "@"
        // stands for the one that this cut may have removed.
        let text = value.utf8.count <= Caps.cleanBytes ? value : String(decoding: value.utf8.prefix(Caps.cleanBytes), as: UTF8.self) + "@"
        // Fast path: plain printable ASCII of acceptable length.
        if text.utf8.count <= max, text.utf8.allSatisfy({ $0 >= 0x20 && $0 < 0x7F && $0 != 0x3A }) { return text }
        let s = Secrets.maskURLs(text)
        var out = String(s.unicodeScalars.map { scalar -> Character in
            if scalar.value < 0x20 && scalar != "\n" && scalar != "\t" { return " " }
            // Bidi overrides would let a name lie about its extension.
            if (0x202A...0x202E).contains(scalar.value) || (0x2066...0x2069).contains(scalar.value) { return "�" }
            return Character(scalar)
        })
        if out.count > max { out = String(out.prefix(max)) + "…" }
        return out
    }
}

extension String {
    func leftPad(_ n: Int, with c: Character = "0") -> String {
        count >= n ? self : String(repeating: c, count: n - count) + self
    }
}
