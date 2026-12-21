import AppKit
import Core
import UniformTypeIdentifiers

/// Text and icons for rows. Type lookups are cached per extension.
@MainActor
final class FolderFormat {
    private let locale: Locale
    private let dates: DateFormatter
    private struct TypeKey: Hashable { let ext: String; let directory: Bool }
    private struct TypeInfo { let kind: String; let icon: NSImage; let isPackage: Bool }
    private var types: [TypeKey: TypeInfo] = [:]

    init(locale: Locale = L10n.locale, timeZone: TimeZone = .current) {
        self.locale = locale
        dates = DateFormatter()
        dates.locale = locale
        dates.timeZone = timeZone
        dates.dateStyle = .medium
        dates.timeStyle = .short
    }

    func size(_ value: Int64) -> String { L10n.bytes(value, locale: locale) }
    func date(_ value: Date?) -> String { value.map(dates.string(from:)) ?? "--" }

    private func info(_ e: FolderEntry) -> TypeInfo {
        let key = TypeKey(ext: e.fileExtension, directory: e.kind == .folder)
        if let hit = types[key] { return hit }
        let made: TypeInfo
        if key.directory {
            let type = key.ext.isEmpty ? nil : UTType(filenameExtension: key.ext, conformingTo: .directory)
            if let type, !type.isDynamic, type.conforms(to: .package) || type.conforms(to: .bundle) {
                made = TypeInfo(kind: Self.sentence(type.localizedDescription) ?? L10n.f("%@ file", key.ext.uppercased()),
                                icon: NSWorkspace.shared.icon(for: type), isPackage: true)
            } else {
                made = TypeInfo(kind: L10n.t("Folder"), icon: NSWorkspace.shared.icon(for: .folder), isPackage: false)
            }
        } else {
            let type = key.ext.isEmpty ? nil : UTType(filenameExtension: key.ext)
            let fallback = key.ext.isEmpty ? L10n.t("Document") : L10n.f("%@ file", key.ext.uppercased())
            made = TypeInfo(kind: Self.sentence(type.flatMap { $0.isDynamic ? nil : $0.localizedDescription }) ?? fallback,
                            icon: NSWorkspace.shared.icon(for: type ?? .data), isPackage: false)
        }
        types[key] = made
        return made
    }

    /// UTI descriptions are mixed case ("text", "PNG image"); rows start with a capital.
    static func sentence(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s.capitalisedFirst(turkish: L10n.isTurkish)
    }

    func kind(_ e: FolderEntry) -> String {
        switch e.kind {
        case .symlink: return L10n.t("Symbolic link")
        case .other: return L10n.t("Special file")
        case .file, .folder: return info(e).kind
        }
    }

    func isPackage(_ e: FolderEntry) -> Bool { e.kind == .folder && info(e).isPackage }

    func icon(_ e: FolderEntry, path: String) -> NSImage {
        // Apps and other packages carry their own icon.
        if isPackage(e) && !e.dataless { return NSWorkspace.shared.icon(forFile: path) }
        return info(e).icon
    }
}
