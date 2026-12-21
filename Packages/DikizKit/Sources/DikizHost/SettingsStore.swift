import Combine
import Core
import Foundation
import Security
import TypeCatalog

/// Settings the host app edits. Every change is written to the App Group at once; the
/// extensions re-read `SharedSettings.load()` on each request, so the app never has to run
/// for them to work (no settings = the defaults in `SharedSettings`).
@MainActor
public final class SettingsStore: ObservableObject {
    public static let fontSizeRange: ClosedRange<Double> = 9...24

    public let defaults: UserDefaults?
    @Published public private(set) var settings: SharedSettings

    /// False when this process may not use the App Group (unsigned or wrongly signed build,
    /// `swift test`): changes then live only in memory and the extensions keep their defaults.
    public let isAppGroupAvailable: Bool

    /// `defaults`: a test suite; nil = the App Group, if the process is entitled to it.
    public init(defaults: UserDefaults? = nil, appGroupAvailable: Bool = AppGroupAccess.isEntitled) {
        let d = defaults ?? (appGroupAvailable ? SharedSettings.defaults() : nil)
        self.defaults = d
        self.isAppGroupAvailable = appGroupAvailable && d != nil
        self.settings = SharedSettings.load(from: d)
    }

    public func update(_ change: (inout SharedSettings) -> Void) {
        var next = settings
        change(&next)
        next.codeFontSize = Self.clampFontSize(next.codeFontSize)
        guard next != settings else { return }
        settings = next
        next.save(to: defaults)
    }

    public func reload() { settings = SharedSettings.load(from: defaults) }

    public func resetToDefaults() { update { $0 = SharedSettings() } }

    public func isFamilyEnabled(_ key: String) -> Bool { !settings.disabledFamilies.contains(key) }

    public func setFamily(_ key: String, enabled: Bool) {
        update { s in
            if enabled { s.disabledFamilies.remove(key) } else { s.disabledFamilies.insert(key) }
        }
    }

    public func setAllFamilies(enabled: Bool) {
        update { s in s.disabledFamilies = enabled ? [] : Set(FamilyCatalog.all().map(\.key)) }
    }

    public static func clampFontSize(_ v: Double) -> Double {
        guard v.isFinite else { return SharedSettings().codeFontSize }
        return min(max(v.rounded(), fontSizeRange.lowerBound), fontSizeRange.upperBound)
    }
}

/// `UserDefaults(suiteName:)` succeeds for any name, entitled or not, so it cannot tell whether
/// the extensions will see what the app writes. The signature can.
public enum AppGroupAccess {
    public static let entitlement = "com.apple.security.application-groups"

    /// The running process is signed with our App Group.
    public static let isEntitled: Bool = groups(ofSelf: entitlement).contains(Brand.appGroup)

    static func groups(ofSelf key: String) -> [String] {
        guard let task = SecTaskCreateFromSelf(nil) else { return [] }
        return SecTaskCopyValueForEntitlement(task, key as CFString, nil) as? [String] ?? []
    }
}

/// One switch in the Families pane. The key is `Appex.family`, the value the extensions
/// check (`SharedSettings.isEnabled`). Preview and thumbnail appexes of the same family share
/// a key (plain, print3d, media), so one switch turns both off.
public struct ToggleFamily: Identifiable, Hashable, Sendable {
    public let key: String
    public let appexes: [Appex]
    /// Catalog families whose files these appexes serve (MediaThumbnail also draws design,
    /// ebook and package thumbnails).
    public let catalogFamilies: [String]
    public let typeCount: Int
    public let sampleExtensions: [String]
    public var id: String { key }

    public var hasPreview: Bool { appexes.contains { $0.kind == .preview } }
    public var hasThumbnail: Bool { appexes.contains { $0.kind == .thumbnail } }
}

public enum FamilyCatalog {
    /// Display order; families missing here (added later by integration) are appended.
    public static let order = ["code", "text", "markdown", "plain", "data", "print3d", "archive",
                               "package", "media", "design", "ebook", "diagram", "folder"]

    public static func all(entries: [CatalogEntry] = Catalog.all) -> [ToggleFamily] {
        var keys = order.filter { k in Appex.allCases.contains { $0.family == k } }
        for a in Appex.allCases where !keys.contains(a.family) { keys.append(a.family) }
        return keys.map { key in
            let appexes = Appex.allCases.filter { $0.family == key }
            let names = Set(appexes.map(\.rawValue))
            let served = entries.filter { e in
                (e.preview.map(names.contains) ?? false) || (e.thumbnail.map(names.contains) ?? false)
            }
            var families: [String] = []
            for e in served where !families.contains(e.family) { families.append(e.family) }
            var samples: [String] = []
            for e in served {
                for x in e.extensions.map({ "." + $0 }) + e.filenames where !samples.contains(x) {
                    if samples.count < 10 { samples.append(x) }
                }
            }
            return ToggleFamily(key: key, appexes: appexes, catalogFamilies: families,
                                typeCount: served.count, sampleExtensions: samples)
        }
    }
}
