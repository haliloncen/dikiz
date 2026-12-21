import AppKit
import Core
import RenderKit

/// View factory for the MediaPreview appex.
/// Routes by format (extension, UTI, magic bytes); every renderer degrades to an info card
/// instead of throwing, because Quick Look does not fall back to another extension.
public enum MediaPreview {
    static let log = DikizLog(category: "media")

    @MainActor
    public static func makeView(for input: PreviewInput) async throws -> NSView {
        let head = [UInt8]((try? FileReading.prefix(of: input.url, maxBytes: 4096)) ?? Data())
        guard let kind = MediaKind.detect(url: input.url, contentType: input.contentType, head: head) else {
            return input.stubCard(family: "Media")
        }
        do {
            return try await view(kind: kind, input: input)
        } catch {
            log.logger.notice("media preview fallback kind=\(kind.rawValue, privacy: .public) error=\(String(describing: error), privacy: .private)")
            return errorCard(kind: kind, url: input.url, error: error)
        }
    }

    @MainActor
    static func view(kind: MediaKind, input: PreviewInput) async throws -> NSView {
        switch kind {
        case .subtitles: return try SubtitleRender.makeView(url: input.url)
        case .qoi, .apng, .pcx, .xbm, .xpm, .wbmp, .psb: return try NicheImages.makeView(kind: kind, url: input.url)
        case .exr: return try EXRRender.makeView(url: input.url)
        case .eps: return try EPSRender.makeView(url: input.url)
        case .woff, .woff2: return try FontRender.makeView(url: input.url, kind: kind)
        case .xiphAudio: return try AudioRender.makeView(url: input.url)
        case .midi: return try MIDIRender.makeView(url: input.url)
        case .matroska: return try await MatroskaRender.makeView(url: input.url)
        }
    }

    /// Card shown when a file cannot be decoded: name, format, size and the reason.
    @MainActor
    static func errorCard(kind: MediaKind, url: URL, error: Error) -> NSView {
        var rows = [CardView.Row(L10n.t("Format"), kind.displayName)]
        if let size = FileReading.size(of: url) { rows.append(CardView.Row(L10n.t("Size"), Fmt.bytes(size))) }
        rows.append(CardView.Row(L10n.t("Problem"), String(describing: error)))
        return CardView(title: url.lastPathComponent, subtitle: L10n.t("This file could not be shown."), rows: rows, kind: .error)
    }
}
