import Foundation
import TypeCatalog

/// Apple's own Quick Look type lists, the input of `QuickLookPredictor`.
///
/// Provenance: read from the running **macOS 27.3** on 2026-12-19 and checked against real Quick Look
/// on that Mac.
/// - `internallyClaimedTypes`, `externalGeneratorsPreferred`, `claimedAVTypes`, `textGeneratorTypes`:
///   class methods of `QLUTIManager` (QuickLookSupport.framework, objc runtime, pure getters).
/// - `secureThumbnailClaims`: `QLSupportedContentTypes` of the ExtensionKit appexes in
///   /System/Library/ExtensionKit/Extensions (extension point `com.apple.quicklook.thumbnail.secure`).
/// - `hydraTypes`: `QLSupportedContentTypes` of /System/Library/PrivateFrameworks/Hydra.framework/Plugins/*.appex.
/// - `thirdPartyThumbnailForbiddenExtensions`: a Swift `Set` inside QuickLookThumbnailingDaemon, decoded
///   from the dyld shared cache (not readable from a script). The list lives in
///   `TypeCatalog.ThumbnailAgentRules.forbiddenExtensions`, which the catalog validator also uses, so the
///   catalog and the prediction cannot disagree.
///
/// After a macOS update run `python3 -I scripts/apple-ql-lists.py --check` (read-only): it prints the lists
/// of the running system and the differences to this file. Apple has widened the lists over releases
/// (property lists became overridable in Big Sur, XML in Monterey).
public struct AppleQuickLookLists: Sendable, Equatable {
    /// The system these lists were read from.
    public var system: String
    /// Quick Look never asks any extension (Apple's or another app's) for these exact types: previews and
    /// thumbnails come from its built-in viewers. Subtypes are not included (.log, .tsv and .patch reach Dikiz).
    public var internallyClaimedTypes: Set<String>
    /// The audio/video part of `internallyClaimedTypes`. Not absolute: .ogg, .flac and TypeScript .ts
    /// (MPEG-TS type) previews and the flac/ogg/opus thumbnails reached Dikiz (probably gated on whether
    /// the file plays). The predictor therefore applies the normal rules to these.
    public var claimedAVTypes: Set<String>
    /// Another app's exact claim beats Apple's for these types.
    public var externalGeneratorsPreferred: Set<String>
    /// Apple's built-in text generator claims these exactly; it is not an extension, so turning off
    /// QLPreviewGenerationExtension does not hand them over (measured with .odt).
    public var textGeneratorTypes: Set<String>
    /// Apple's ExtensionKit thumbnail extensions (bundle id -> claims). They are not in pluginkit or
    /// System Settings and cannot be turned off.
    public var secureThumbnailClaims: [String: [String]]
    /// Apple's 3D extensions (Hydra). The preview one can be ignored per user with pluginkit; the
    /// thumbnail agent does not honour elections for Apple extensions, so the thumbnail one stays.
    public var hydraPreviewBundleID: String
    public var hydraThumbnailBundleID: String
    public var hydraTypes: [String]
    /// STL, OBJ and PLY: the Hydra types Dikiz claims.
    public var hydraTakeoverTypes: Set<String>
    /// The thumbnail agent refuses to register a non-Apple thumbnail extension for a type with one of these
    /// filename extensions (log: "trying to register for a prohibited filename extension").
    public var thirdPartyThumbnailForbiddenExtensions: Set<String>

    /// Quick Look draws this type itself, whatever any extension claims.
    public func isAlwaysApple(_ uti: String) -> Bool {
        internallyClaimedTypes.contains(uti) && !claimedAVTypes.contains(uti)
    }

    /// Thumbnails for files with this extension never come from another app's extension.
    public func forbidsThirdPartyThumbnail(extension ext: String) -> Bool {
        thirdPartyThumbnailForbiddenExtensions.contains(ext.lowercased())
    }

    /// The lists for the running system. Only one set is known so far.
    public static var current: AppleQuickLookLists { macOS27_3 }

    public static let macOS27_3 = AppleQuickLookLists(
        system: "macOS 27.3 (read 2026-12-19)",
        internallyClaimedTypes: [
            "com.adobe.pdf", "com.apple.atx", "com.apple.coreaudio-format", "com.apple.flat-rtfd", "com.apple.icns",
            "com.apple.iwork.keynote.key", "com.apple.iwork.keynote.kth", "com.apple.iwork.keynote.sffkey",
            "com.apple.iwork.keynote.sffkth", "com.apple.iwork.numbers.numbers", "com.apple.iwork.numbers.sffnumbers",
            "com.apple.iwork.numbers.sfftemplate", "com.apple.iwork.numbers.template", "com.apple.iwork.pages.pages",
            "com.apple.iwork.pages.sffpages", "com.apple.iwork.pages.sfftemplate", "com.apple.iwork.pages.template",
            "com.apple.live-photo", "com.apple.localized-pdf-bundle", "com.apple.m4a-audio", "com.apple.m4v-video",
            "com.apple.mpeg-4-ringtone", "com.apple.pict", "com.apple.protected-mpeg-4-audio",
            "com.apple.protected-mpeg-4-audio-b", "com.apple.quicktime-audio", "com.apple.quicktime-movie", "com.apple.rtfd",
            "com.apple.web-internet-location", "com.audible.aa-audiobook", "com.audible.aax-audiobook", "com.compuserve.gif",
            "com.microsoft.excel.xla", "com.microsoft.excel.xls", "com.microsoft.excel.xlt", "com.microsoft.powerpoint.pot",
            "com.microsoft.powerpoint.pps", "com.microsoft.powerpoint.ppt", "com.microsoft.waveform-audio",
            "com.microsoft.word.doc", "com.microsoft.word.dot", "com.sony.wave64", "org.3gpp.adaptive-multi-rate-audio",
            "org.openxmlformats.presentationml.presentation", "org.openxmlformats.presentationml.presentation.macroenabled",
            "org.openxmlformats.presentationml.slideshow", "org.openxmlformats.presentationml.slideshow.macroenabled",
            "org.openxmlformats.presentationml.template", "org.openxmlformats.presentationml.template.macroenabled",
            "org.openxmlformats.spreadsheetml.sheet", "org.openxmlformats.spreadsheetml.sheet.macroenabled",
            "org.openxmlformats.spreadsheetml.template", "org.openxmlformats.spreadsheetml.template.macroenabled",
            "org.openxmlformats.wordprocessingml.document", "org.openxmlformats.wordprocessingml.document.macroenabled",
            "org.openxmlformats.wordprocessingml.template", "org.openxmlformats.wordprocessingml.template.macroenabled",
            "org.xiph.flac", "org.xiph.ogg-audio", "public.3gpp", "public.3gpp2", "public.aac-audio", "public.ac3-audio",
            "public.aifc-audio", "public.aiff-audio", "public.au-audio", "public.avci", "public.avi", "public.calendar-event",
            "public.comma-separated-values-text", "public.dv-movie", "public.enhanced-ac3-audio", "public.heic",
            "public.heics", "public.heif", "public.html", "public.jpeg", "public.jpeg-2000", "public.mp2", "public.mp3",
            "public.mp4a-loas", "public.mpeg", "public.mpeg-2-transport-stream", "public.mpeg-2-video", "public.mpeg-4",
            "public.mpeg-4-audio", "public.plain-text", "public.png", "public.rtf", "public.svg-image", "public.tiff",
            "public.vcard",
        ],
        claimedAVTypes: [
            "com.apple.coreaudio-format", "com.apple.m4a-audio", "com.apple.m4v-video", "com.apple.mpeg-4-ringtone",
            "com.apple.protected-mpeg-4-audio", "com.apple.protected-mpeg-4-audio-b", "com.apple.quicktime-audio",
            "com.apple.quicktime-movie", "com.audible.aa-audiobook", "com.audible.aax-audiobook",
            "com.microsoft.waveform-audio", "com.sony.wave64", "org.3gpp.adaptive-multi-rate-audio", "org.xiph.flac",
            "org.xiph.ogg-audio", "public.3gpp", "public.3gpp2", "public.aac-audio", "public.ac3-audio", "public.aifc-audio",
            "public.aiff-audio", "public.au-audio", "public.avi", "public.dv-movie", "public.enhanced-ac3-audio", "public.mp2",
            "public.mp3", "public.mp4a-loas", "public.mpeg", "public.mpeg-2-transport-stream", "public.mpeg-2-video",
            "public.mpeg-4", "public.mpeg-4-audio",
        ],
        externalGeneratorsPreferred: [
            "com.adobe.illustrator.ai-image", "com.apple.property-list", "net.daringfireball.markdown", "org.xiph.flac",
            "public.json", "public.xml",
        ],
        textGeneratorTypes: [
            "com.apple.property-list", "com.apple.rtfd", "org.oasis-open.opendocument.text", "public.json",
            "public.plain-text", "public.rtf", "public.xml",
        ],
        secureThumbnailClaims: [
            "com.apple.quicklook.thumbnail.AudiovisualExtension": ["public.audiovisual-content"],
            "com.apple.quicklook.thumbnail.CalendarExtension": [
                "com.apple.ical.bookmark", "com.apple.ical.bookmark.todo", "com.apple.ical.ics", "com.apple.ical.ics.event",
                "com.apple.ical.ics.todo",
            ],
            "com.apple.quicklook.thumbnail.ClippingsExtension": ["com.apple.finder.pictclipping", "com.apple.finder.textclipping"],
            "com.apple.quicklook.thumbnail.ContactExtension": ["public.vcard", "com.apple.addressbook.person", "com.apple.addressbook.group"],
            "com.apple.quicklook.thumbnail.FontExtension": ["public.font"],
            "com.apple.quicklook.thumbnail.ImageExtension": [
                "public.image", "com.apple.live-photo", "com.apple.private.live-photo-bundle", "com.apple.live-photo-bundle",
                "public.svg-image",
            ],
            "com.apple.quicklook.thumbnail.MarkdownExtension": ["net.daringfireball.markdown"],
            "com.apple.quicklook.thumbnail.OfficeExtension": [
                "com.microsoft.word.doc", "com.microsoft.word.dot", "com.microsoft.word.stationery", "com.microsoft.excel.xls",
                "com.microsoft.excel.xlt", "com.microsoft.powerpoint.ppt", "com.microsoft.powerpoint.pot",
                "com.microsoft.powerpoint.pps", "org.openxmlformats.wordprocessingml.document",
                "org.openxmlformats.wordprocessingml.template", "org.openxmlformats.wordprocessingml.document.macroenabled",
                "org.openxmlformats.wordprocessingml.template.macroenabled", "org.openxmlformats.spreadsheetml.sheet",
                "org.openxmlformats.spreadsheetml.template", "org.openxmlformats.spreadsheetml.sheet.macroenabled",
                "org.openxmlformats.spreadsheetml.template.macroenabled", "org.openxmlformats.presentationml.presentation",
                "org.openxmlformats.presentationml.template.macroenabled", "org.openxmlformats.presentationml.template",
                "org.openxmlformats.presentationml.presentation.macroenabled", "org.openxmlformats.presentationml.slideshow",
                "org.openxmlformats.presentationml.slideshow.macroenabled", "public.comma-separated-values-text",
            ],
            "com.apple.quicklook.thumbnail.PackageExtension": ["com.apple.package"],
            "com.apple.quicklook.thumbnail.TextExtension": [
                "public.plain-text", "public.rtf", "com.apple.rtfd", "com.apple.property-list", "public.xml", "public.json",
                "org.oasis-open.opendocument.text",
            ],
            "com.apple.quicklook.thumbnail.WebExtension": ["com.apple.webarchive", "public.html", "public.xhtml"],
        ],
        hydraPreviewBundleID: "com.apple.HydraQLPreviewExtension",
        hydraThumbnailBundleID: "com.apple.HydraQLThumbnailExtension",
        hydraTypes: [
            "com.pixar.universal-scene-description", "com.pixar.universal-scene-description-binary",
            "com.pixar.universal-scene-description-utf8", "io.aswf.materialx", "public.alembic",
            "public.standard-tesselated-geometry-format", "public.geometry-definition-format", "public.polygon-file-format",
        ],
        hydraTakeoverTypes: [
            "public.standard-tesselated-geometry-format", "public.geometry-definition-format", "public.polygon-file-format",
        ],
        thirdPartyThumbnailForbiddenExtensions: ThumbnailAgentRules.forbiddenExtensions)

    /// Apple's extensions as these lists describe them, for answers without a pluginkit scan (the app's
    /// "Try a File" pane). `hydraPreviewIgnored`: the user (or Dikiz) ignored Hydra's preview with pluginkit.
    public func appleExtensions(hydraPreviewIgnored: Bool) -> [InstalledExtension] {
        var out: [InstalledExtension] = [
            InstalledExtension(bundleID: hydraPreviewBundleID, point: .preview, owner: .apple,
                               election: hydraPreviewIgnored ? .disabled : .automatic, displayName: "Hydra",
                               supportedTypes: hydraTypes),
            InstalledExtension(bundleID: hydraThumbnailBundleID, point: .thumbnail, owner: .apple, displayName: "Hydra",
                               supportedTypes: hydraTypes),
        ]
        for (id, types) in secureThumbnailClaims.sorted(by: { $0.key < $1.key }) {
            out.append(InstalledExtension(bundleID: id, point: .thumbnail, owner: .apple, displayName: id,
                                          supportedTypes: types, isExtensionKit: true))
        }
        return out
    }
}
