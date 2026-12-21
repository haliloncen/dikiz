import AppKit
import Core
import RenderKit
import SecretSniff
import TextCore

/// Which Data format a file is (catalog entry first, then extension, then content sniffing).
public enum DataKind: Equatable, Sendable {
    case delimited, plist, localisation(LocFormat), sqlite, har, tfstate, torrent, profile, vpn

    public static func detect(url: URL, catalogEntryID: String? = nil, contentType: String? = nil) -> DataKind? {
        let ext = url.pathExtension.lowercased()
        if let k = byExtension(ext) { return k }
        switch catalogEntryID {
        case "csv-tsv": return .delimited
        case "plist": return .plist
        case "sqlite": return .sqlite
        case "torrent": return .torrent
        default: break
        }
        switch contentType {
        case "public.comma-separated-values-text", "public.tab-separated-values-text": return .delimited
        case "com.apple.property-list", "com.apple.xml-property-list", "com.apple.binary-property-list": return .plist
        case "com.apple.mobileconfig": return .profile
        case "com.apple.xcode.strings-text": return .localisation(.strings)
        case "com.apple.xcode.strings-dictionary": return .localisation(.stringsdict)
        case "com.apple.xcode.xcstrings": return .localisation(.xcstrings)
        case "org.oasis-open.xliff": return .localisation(.xliff)
        default: break
        }
        return sniff(url)
    }

    static func byExtension(_ ext: String) -> DataKind? {
        switch ext {
        case "csv", "tsv", "tab", "psv": return .delimited
        case "plist", "entitlements", "xcprivacy", "bplist": return .plist
        case "sqlite", "sqlite3", "db", "db3", "s3db", "sl3": return .sqlite
        case "har": return .har
        case "tfstate": return .tfstate
        case "torrent": return .torrent
        case "mobileconfig": return .profile
        case "ovpn": return .vpn
        default: return LocFormat(extension: ext).map { .localisation($0) }
        }
    }

    static func sniff(_ url: URL) -> DataKind? {
        guard let head = try? FileReading.prefix(of: url, maxBytes: 512), !head.isEmpty else { return nil }
        if SQLiteHeader(head) != nil || head.starts(with: Array("SQLite format 3".utf8)) { return .sqlite }
        if head.starts(with: Array("bplist".utf8)) { return .plist }
        let text = String(decoding: head, as: UTF8.self)
        if text.hasPrefix("d8:announce") || text.hasPrefix("d4:info") || text.hasPrefix("d13:announce-list") { return .torrent }
        if text.contains("<plist") { return .plist }
        if text.contains("\"terraform_version\"") { return .tfstate }
        if text.contains("\"log\"") && text.contains("\"entries\"") || text.contains("\"creator\"") && text.contains("\"log\"") { return .har }
        return nil
    }
}

/// View factory for the DataPreview appex. Parses off the main thread, builds an
/// AppKit view, and answers every failure with a card instead of throwing (Quick Look does not
/// fall back to another extension).
public enum DataPreview {
    @MainActor
    public static func makeView(for input: PreviewInput) async throws -> NSView {
        let url = input.url
        let name = url.lastPathComponent
        let kind = DataKind.detect(url: url, catalogEntryID: input.catalogEntryID, contentType: input.contentType)
        let started = Date()
        let model = await ParserThread.run { DataLoader.load(url: url, kind: kind) }
        let view = DataLoader.view(for: model, name: name, url: url, contentType: input.contentType)
        switch input.settings.theme {
        case .light: view.appearance = NSAppearance(named: .aqua)
        case .dark: view.appearance = NSAppearance(named: .darkAqua)
        case .system: break
        }
        DataLoader.log.logger.debug("data preview kind=\(String(describing: kind), privacy: .public) ms=\(Int(Date().timeIntervalSince(started) * 1000), privacy: .public)")
        return view
    }

    /// Masked VPN view for callers outside this appex (CodePreview's WireGuard `.conf`).
    @MainActor
    public static func makeVPNView(for url: URL) -> NSView? {
        guard let config = try? VPNConfigParser.load(url) else { return nil }
        return DataViews.vpn(config, name: url.lastPathComponent)
    }
}

/// Parsed content, ready for a view.
enum DataModel {
    case table(DelimitedTable)
    case plist(PlistDocument)
    case localisation(LocTable)
    case sqlite(SQLiteSummary, SQLiteReader, SQLiteRows?)
    case notSQLite(Int64, Data)
    case har(HARDocument)
    case tfstate(TFState)
    case torrent(TorrentInfo)
    case profile(ConfigProfile)
    case vpn(VPNConfig)
    case text(String, reason: String)
    case tooLarge(String, Int64, extra: String?)
    case secret(String)
    case failure(format: String, reason: String)
    case unknown
}

enum DataLoader {
    static let log = DikizLog(appex: .dataPreview)

    /// Formats whose secrets are masked structurally: a content-marker hit still shows them masked.
    static func masksStructurally(_ kind: DataKind?) -> Bool {
        switch kind {
        case .har?, .tfstate?, .profile?, .vpn?, .sqlite?: return true
        default: return false
        }
    }

    static func load(url: URL, kind: DataKind?) -> DataModel {
        let verdict = SecretSniff.check(url: url)
        if case .secret(let reason) = verdict, reason.hasPrefix("name") || !masksStructurally(kind) {
            return .secret(reason)
        }
        guard let kind else { return .unknown }
        let size = FileReading.size(of: url) ?? 0
        if size == 0 { return .failure(format: formatName(kind), reason: L("The file is empty.")) }
        let deadline = Date().addingTimeInterval(Limits.previewFirstContentBudget * 0.6)
        do {
            switch kind {
            case .delimited:
                return .table(try DelimitedParser.load(url, deadline: deadline))
            case .plist:
                do { return .plist(try PlistTreeBuilder.load(url, deadline: deadline)) } catch FileReadingError.tooLarge(_, let n) {
                    return .tooLarge(formatName(kind), n, extra: nil)
                } catch {
                    return textOrFailure(url, kind: kind, reason: String(describing: error))
                }
            case .localisation(let f):
                do { return .localisation(try LocalisationParser.load(url, format: f, deadline: deadline)) } catch FileReadingError.tooLarge(_, let n) {
                    return .tooLarge(formatName(kind), n, extra: nil)
                } catch {
                    return textOrFailure(url, kind: kind, reason: String(describing: error))
                }
            case .sqlite:
                guard SQLiteReader.isSQLite(url) else {
                    return .notSQLite(size, (try? FileReading.prefix(of: url, maxBytes: 32)) ?? Data())
                }
                let reader = try SQLiteReader(url: url)
                let summary = try SQLiteSummary.read(reader)
                var first: SQLiteRows?
                if let t = summary.tables.first { first = reader.firstRows(of: t.object.name, limit: SQLiteBrowser.rowLimit) }
                else if let v = summary.views.first { first = reader.firstRows(of: v.name, limit: SQLiteBrowser.rowLimit) }
                return .sqlite(summary, reader, first)
            case .har:
                do { return .har(try HARReader.load(url, deadline: deadline)) } catch JSONDocError.tooLarge(let n) {
                    return .tooLarge(formatName(kind), n, extra: LF("%@ requests", "~" + DataFormat.count(HARReader.approximateEntryCount(url))))
                }
            case .tfstate:
                do { return .tfstate(try TFStateReader.load(url)) } catch JSONDocError.tooLarge(let n) {
                    return .tooLarge(formatName(kind), n, extra: nil)
                }
            case .torrent:
                return .torrent(try TorrentParser.load(url))
            case .profile:
                return .profile(try ConfigProfileReader.load(url, deadline: deadline))
            case .vpn:
                return .vpn(try VPNConfigParser.load(url))
            }
        } catch FileReadingError.tooLarge(_, let n) {
            return .tooLarge(formatName(kind), n, extra: nil)
        } catch {
            return .failure(format: formatName(kind), reason: String(describing: error))
        }
    }

    /// Unparseable text formats fall back to (sniffed) text; binary ones to a card.
    static func textOrFailure(_ url: URL, kind: DataKind, reason: String) -> DataModel {
        if let decoded = try? TextDecodingBridge.read(url), !SecretGuard.containsSecret(decoded) {
            return .text(decoded, reason: reason)
        }
        return .failure(format: formatName(kind), reason: reason)
    }

    static func formatName(_ kind: DataKind) -> String {
        switch kind {
        case .delimited: return "CSV/TSV"
        case .plist: return "property list"
        case .localisation(let f): return f.label
        case .sqlite: return "SQLite"
        case .har: return "HAR"
        case .tfstate: return "Terraform state"
        case .torrent: return "torrent"
        case .profile: return L("Configuration profile")
        case .vpn: return "VPN"
        }
    }

    @MainActor
    static func view(for model: DataModel, name: String, url: URL, contentType: String?) -> NSView {
        let size = FileReading.size(of: url) ?? 0
        switch model {
        case .table(let t): return DataViews.table(t, name: name)
        case .plist(let p): return DataViews.plist(p, name: name)
        case .localisation(let l): return DataViews.localisation(l, name: name)
        case .sqlite(let s, let r, let first): return DataViews.sqlite(s, reader: r, firstRows: first, name: name)
        case .notSQLite(let n, let head):
            return DataViews.card(title: L("Not an SQLite database"), subtitle: name,
                                  rows: [.init(L("Size"), DataFormat.bytes(n)), .init(L("Header"), DataFormat.hexPreview(head, max: 16)),
                                         .init("", L("The file does not start with the SQLite header; it may be encrypted or another database format."))],
                                  kind: .unsupported)
        case .har(let h): return DataViews.har(h, name: name)
        case .tfstate(let s): return DataViews.tfstate(s, name: name)
        case .torrent(let t): return DataViews.torrent(t, name: name)
        case .profile(let p): return DataViews.profile(p, name: name)
        case .vpn(let v): return DataViews.vpn(v, name: name)
        case .text(let t, let reason): return DataViews.textFallback(t, name: name, reason: reason)
        case .tooLarge(let format, let n, let extra):
            var rows: [CardView.Row] = [.init(L("Format"), format), .init(L("Size"), DataFormat.bytes(n))]
            if let extra { rows.append(.init("", extra)) }
            return DataViews.card(title: name, subtitle: LF("Too large to open in Quick Look (%@).", DataFormat.bytes(n)), rows: rows, kind: .unsupported)
        case .secret:
            return DataViews.card(title: L(SecretSniffTitle.title), subtitle: L(SecretSniffTitle.subtitle), rows: [.init(L("File"), name)], kind: .withheld)
        case .failure(let format, let reason):
            return DataViews.card(title: name, subtitle: LF("Could not read this file as %@.", format),
                                  rows: [.init(L("Size"), DataFormat.bytes(size)), .init("", reason)], kind: .error)
        case .unknown:
            return DataViews.card(title: name, subtitle: L("Could not read this file"),
                                  rows: [.init(L("Size"), DataFormat.bytes(size)), .init(L("Type"), contentType ?? "?")], kind: .unsupported)
        }
    }
}

/// TextCore decoding of a text file head (fallback views).
enum TextDecodingBridge {
    static func read(_ url: URL) throws -> String {
        guard let d = try TextDecoding.read(url, maxBytes: Limits.textShownBytesWhenHuge) else { throw DelimitedError.binary }
        return d.text
    }
}
