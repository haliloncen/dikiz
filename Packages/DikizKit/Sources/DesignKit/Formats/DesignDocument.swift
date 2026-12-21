import CoreGraphics
import Core
import Foundation

/// The design formats this module reads (embedded previews plus structure).
public enum DesignFormat: String, CaseIterable {
    case sketch, krita, openRaster, procreate, aseprite, xmind, xd, indesign, idml, graffle

    public static func from(url: URL) -> DesignFormat? { from(extension: url.pathExtension) }

    public static func from(extension ext: String) -> DesignFormat? {
        switch ext.lowercased() {
        case "sketch": return .sketch
        case "kra": return .krita
        case "ora": return .openRaster
        case "procreate": return .procreate
        case "aseprite", "ase": return .aseprite
        case "xmind": return .xmind
        case "xd": return .xd
        case "indd": return .indesign
        case "idml": return .idml
        case "graffle": return .graffle
        default: return nil
        }
    }

    public var kindName: String {
        switch self {
        case .sketch: return L10n.t("Sketch document")
        case .krita: return L10n.t("Krita document")
        case .openRaster: return L10n.t("OpenRaster image")
        case .procreate: return L10n.t("Procreate artwork")
        case .aseprite: return L10n.t("Aseprite sprite")
        case .xmind: return L10n.t("XMind mind map")
        case .xd: return L10n.t("Adobe XD document")
        case .indesign: return L10n.t("InDesign document")
        case .idml: return L10n.t("InDesign markup (IDML)")
        case .graffle: return L10n.t("OmniGraffle document")
        }
    }
}

/// What the design preview shows: a main image (or page grid, or text body) plus side-panel
/// facts and outlines. Built by `DesignReader`; rendered by `DesignPreview`.
public struct DesignDocument {
    public var kind: String
    public var title: String
    public var image: CGImage?
    public var imageCaption: String?
    public var pixelArt = false
    public var pages: [CGImage] = []
    public var facts: [(String, String)] = []
    public var sections: [InfoText.Section] = []
    public var notices: [String] = []
    public var body: [DocBlock] = []
    /// Text that is not listed (topics past a limit, unshortened titles) but that the embedded
    /// image may show: it is only checked for key material.
    var sniffOnlyText = ""

    public init(kind: String, title: String) { self.kind = kind; self.title = title }

    /// Plain-text summary for golden tests (image sizes instead of pixels).
    public var summary: String {
        var out = InfoText.plain(title: title, kind: kind, facts: facts, sections: sections, notices: notices)
        if let image { out += "\n[image \(image.width)x\(image.height)\(pixelArt ? " pixel-art" : "")\(imageCaption.map { " " + $0 } ?? "")]" }
        if !pages.isEmpty { out += "\n[pages \(pages.count): " + pages.map { "\($0.width)x\($0.height)" }.joined(separator: ", ") + "]" }
        if !body.isEmpty { out += "\n---\n" + DocBlocks.plainText(body) }
        return out
    }

    /// Everything the preview shows as text, unclipped, plus `sniffOnlyText`.
    var sniffText: String {
        [InfoText.plain(title: title, kind: kind, facts: facts, sections: sections, notices: notices),
         DocBlocks.rawText(body), sniffOnlyText].joined(separator: "\n")
    }

    /// Removes everything that came out of the file, the images included: they can
    /// show the same text.
    mutating func mask(title fileTitle: String, facts safeFacts: [(String, String)]) {
        self = DesignDocument(kind: kind, title: fileTitle)
        facts = safeFacts
        notices = [DocSecret.notice]
    }

    func formattedPixels(_ w: Int, _ h: Int) -> String { L10n.f("%d × %d px", w, h) }
}

/// Entry-size caps for container reads.
enum Caps {
    static let image = 96 * 1024 * 1024
    static let thumbnailImage = 32 * 1024 * 1024
    static let xml = 48 * 1024 * 1024
    static let json = 24 * 1024 * 1024
    static let sectionItems = 400
    static let sniffOnly = 2 * 1024 * 1024
    static let bodyText = 200_000
}

/// Small shared helpers for readers.
enum Fmt {
    static func duration(ms: Int) -> String {
        if ms < 1000 { return "\(ms) ms" }
        return String(format: "%.1f s", locale: L10n.locale, Double(ms) / 1000)
    }

    /// Finder-style decimal size in the interface language (`ByteCountFormatter` has no locale).
    static func bytes(_ n: Int64) -> String {
        if n < 1000 { return L10n.n(Int(n), "%d bytes") }
        var v = Double(n) / 1000
        var unit = 0
        while v >= 999.95 && unit < 3 { v /= 1000; unit += 1 }
        return String(format: unit == 0 ? "%.0f %@" : "%.1f %@", locale: L10n.locale, v, ["KB", "MB", "GB", "TB"][unit])
    }

    static func date(_ s: String) -> String { L10n.shortDate(s) }

    /// A number from a file as a whole number, or nil when it is not a plausible one:
    /// `Int(Double)` traps on NaN, infinity and anything past 64 bits.
    static func int(_ d: Double) -> Int? {
        d.isFinite && abs(d) <= 1e9 ? Int(d.rounded()) : nil
    }

    /// "210" or "595.3"; nil for implausible numbers.
    static func number(_ d: Double) -> String? {
        guard let i = int(d) else { return nil }
        return d == d.rounded() ? "\(i)" : String(format: "%.1f", d)
    }

    /// Two numbers from strings like "{2048, 1536}".
    static func pair(_ s: String) -> (Double, Double)? {
        let nums = s.split(whereSeparator: { !"0123456789.-".contains($0) }).compactMap { Double($0) }
        return nums.count >= 2 ? (nums[0], nums[1]) : nil
    }

    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension InfoText.Section {
    /// Section capped at `Caps.sectionItems` items with a "+N more" line.
    static func capped(_ title: String, _ items: [InfoText.Item]) -> InfoText.Section {
        if items.count <= Caps.sectionItems { return InfoText.Section(title: title, items: items) }
        return InfoText.Section(title: title, items: Array(items.prefix(Caps.sectionItems)), more: items.count - Caps.sectionItems)
    }
}
