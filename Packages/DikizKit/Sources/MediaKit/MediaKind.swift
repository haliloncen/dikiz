import Foundation

/// Every format MediaKit renders. Detected from the extension first, then by content
/// (magic numbers), so a mislabelled file still gets the right renderer.
public enum MediaKind: String, CaseIterable, Sendable {
    case subtitles, qoi, apng, pcx, xbm, xpm, wbmp, psb, exr, eps, woff, woff2, xiphAudio, midi, matroska

    static let byExtension: [String: MediaKind] = [
        "srt": .subtitles, "vtt": .subtitles, "ass": .subtitles, "ssa": .subtitles, "sbv": .subtitles,
        "qoi": .qoi, "apng": .apng, "pcx": .pcx, "xbm": .xbm, "xpm": .xpm, "wbmp": .wbmp, "psb": .psb,
        "exr": .exr, "eps": .eps, "epsf": .eps, "epsi": .eps, "ps": .eps,
        "woff": .woff, "woff2": .woff2,
        "flac": .xiphAudio, "ogg": .xiphAudio, "oga": .xiphAudio, "opus": .xiphAudio,
        "mid": .midi, "midi": .midi, "kar": .midi, "rmi": .midi,
        "webm": .matroska, "mka": .matroska,
    ]

    static let byUTI: [String: MediaKind] = [
        "org.w3.webvtt": .subtitles, "public.xbitmap-image": .xbm, "com.adobe.photoshop-large-image": .psb,
        "com.ilm.openexr-image": .exr, "com.adobe.encapsulated-postscript": .eps, "com.adobe.postscript": .eps,
        "org.xiph.flac": .xiphAudio, "org.xiph.ogg-audio": .xiphAudio, "public.midi-audio": .midi,
        "org.webmproject.webm": .matroska, "org.matroska.mka": .matroska,
    ]

    /// Sniffs the first bytes. Returns nil when nothing matches.
    static func sniff(_ head: [UInt8]) -> MediaKind? {
        if head.hasPrefixBytes(Array("qoif".utf8)) { return .qoi }
        if head.hasPrefixBytes([0x76, 0x2F, 0x31, 0x01]) { return .exr }
        if head.hasPrefixBytes(Array("wOFF".utf8)) { return .woff }
        if head.hasPrefixBytes(Array("wOF2".utf8)) { return .woff2 }
        if head.hasPrefixBytes(Array("fLaC".utf8)) || head.hasPrefixBytes(Array("OggS".utf8)) { return .xiphAudio }
        if head.hasPrefixBytes(Array("MThd".utf8)) { return .midi }
        if head.hasPrefixBytes(Array("RIFF".utf8)) && head.hasPrefixBytes(Array("RMID".utf8), at: 8) { return .midi }
        if head.hasPrefixBytes([0x1A, 0x45, 0xDF, 0xA3]) { return .matroska }
        if head.hasPrefixBytes([0xC5, 0xD0, 0xD3, 0xC6]) || head.hasPrefixBytes(Array("%!PS".utf8)) { return .eps }
        if head.hasPrefixBytes(Array("8BPS".utf8)) && head.count > 5 && head[5] == 2 { return .psb }
        if head.hasPrefixBytes([0x89, 0x50, 0x4E, 0x47]) { return .apng }
        let text = String(decoding: head.prefix(512), as: UTF8.self)
        if text.hasPrefix("/* XPM */") || text.hasPrefix("! XPM2") { return .xpm }
        if text.hasPrefix("#define") && text.contains("_width") { return .xbm }
        if text.hasPrefix("WEBVTT") || text.hasPrefix("\u{FEFF}WEBVTT") || text.contains("[Script Info]") { return .subtitles }
        return nil
    }

    /// Kind for a file: content wins when it clearly identifies a different media format.
    static func detect(url: URL, contentType: String?, head: [UInt8]) -> MediaKind? {
        let ext = url.pathExtension.lowercased()
        let byExt = byExtension[ext] ?? contentType.flatMap { byUTI[$0] }
        let sniffed = sniff(head)
        switch (byExt, sniffed) {
        case let (e?, s?):
            // .ogg/.flac/.opus share a family; PNG/APNG and PCX/XBM ambiguity: trust the extension.
            if e == s { return e }
            if e == .apng || s == .apng { return e }
            if [.qoi, .exr, .woff, .woff2, .xiphAudio, .midi, .matroska, .eps].contains(s) { return s }
            return e
        case let (e?, nil): return e
        case let (nil, s?): return s
        default: return nil
        }
    }

    var displayName: String {
        switch self {
        case .subtitles: return L10n.t("Subtitles")
        case .qoi: return "QOI"
        case .apng: return "APNG"
        case .pcx: return "PCX"
        case .xbm: return "XBM"
        case .xpm: return "XPM"
        case .wbmp: return "WBMP"
        case .psb: return "PSB"
        case .exr: return "OpenEXR"
        case .eps: return "PostScript"
        case .woff: return "WOFF"
        case .woff2: return "WOFF2"
        case .xiphAudio: return L10n.t("Audio")
        case .midi: return "MIDI"
        case .matroska: return "Matroska"
        }
    }

    var badge: String? {
        switch self {
        case .subtitles, .xiphAudio, .matroska: return nil
        default: return displayName
        }
    }
}
