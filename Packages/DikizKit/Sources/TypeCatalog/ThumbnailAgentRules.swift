import Foundation

/// What macOS's thumbnail agent (`com.apple.quicklook.ThumbnailsAgent`) accepts from a non-Apple thumbnail
/// extension. One copy for both sides: the catalog (CatalogTool's validator and generator decide what the
/// thumbnail appexes list) and the app's prediction (`DikizHost.AppleQuickLookLists` / `QuickLookPredictor`
/// decide what Try a File and Diagnostics say). Edit only here.
public enum ThumbnailAgentRules {
    /// The agent refuses to register a non-Apple thumbnail extension for a type with one of these filename
    /// extensions (log: "trying to register for a prohibited filename extension"): keys, certificates, password
    /// stores and databases. macOS 27.3 (read 2026-12-19): a Swift `Set` inside QuickLookThumbnailingDaemon,
    /// decoded from the dyld shared cache; not readable from a script, so `scripts/apple-ql-lists.py` only
    /// prints it. Re-check after a macOS update.
    public static let forbiddenExtensions: Set<String> = [
        "ssl", "tls", "pem", "der", "p12", "pfx", "crt", "cer", "p7b", "p7c", "dat", "key", "keys", "aes",
        "keystore", "jks", "ppk", "rdp", "kdbx", "kdb", "sqlite", "db", "1pif", "agilekeychain",
        "agilekeychain_zip", "gnupg", "aws", "ovpn", "rsa", "dsa", "ecdsa", "gpg", "asc", "oauth", "recovery",
        "luks", "tc", "hc", "bitlocker", "openvpn", "filezilla", "winscp", "putty", "vnc", "db-wal", "db-shm",
        "sqlite3-wal", "sqlite3-shm", "keychain-db",
    ]

    public static func forbids(extension ext: String) -> Bool {
        forbiddenExtensions.contains(ext.lowercased())
    }

    /// The ids a thumbnail extension lists for one catalog entry: every claimed id except the entry's
    /// `thumbnail_exclude` and the `dyn.*` ids (the agent ignores dyn claims, and a dyn id cut
    /// MediaThumbnail's list). The generator writes exactly these; the app's catalog fallback reads the same.
    public static func thumbnailClaims(_ claimed: [String], excluding excluded: [String]) -> [String] {
        let skip = Set(excluded)
        return claimed.filter { !skip.contains($0) && !$0.hasPrefix("dyn.") }
    }
}
