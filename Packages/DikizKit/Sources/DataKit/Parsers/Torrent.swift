import Core
import CryptoKit
import Foundation

/// A bencoded value. Byte strings stay bytes (paths and names are decoded later).
public indirect enum BValue: Equatable {
    case int(Int64)
    case bytes([UInt8])
    case list([BValue])
    case dict([(key: [UInt8], value: BValue)])

    public static func == (a: BValue, b: BValue) -> Bool {
        switch (a, b) {
        case (.int(let x), .int(let y)): return x == y
        case (.bytes(let x), .bytes(let y)): return x == y
        case (.list(let x), .list(let y)): return x == y
        case (.dict(let x), .dict(let y)): return x.count == y.count && zip(x, y).allSatisfy { $0.key == $1.key && $0.value == $1.value }
        default: return false
        }
    }

    public subscript(_ key: String) -> BValue? {
        guard case .dict(let pairs) = self else { return nil }
        let k = Array(key.utf8)
        return pairs.first { $0.key == k }?.value
    }

    public var string: String? {
        guard case .bytes(let b) = self else { return nil }
        return String(bytes: b, encoding: .utf8) ?? String(decoding: b, as: UTF8.self)
    }

    public var int: Int64? { if case .int(let i) = self { return i }; return nil }
    public var list: [BValue]? { if case .list(let l) = self { return l }; return nil }
    public var byteCount: Int? { if case .bytes(let b) = self { return b.count }; return nil }
}

public enum BencodeError: Error, CustomStringConvertible, Equatable {
    case unexpectedEnd
    case invalid(String, Int)
    case tooDeep
    case tooLarge

    public var description: String {
        switch self {
        case .unexpectedEnd: return "unexpected end of data"
        case .invalid(let what, let at): return "invalid \(what) at byte \(at)"
        case .tooDeep: return "nesting too deep"
        case .tooLarge: return "too many values"
        }
    }
}

/// Strict, bounded bencode decoder that also records where the top-level "info" value lies
/// (the info hash is a hash of those exact bytes).
public struct BencodeDecoder {
    let bytes: [UInt8]
    var pos = 0
    var depth = 0
    var values = 0
    public private(set) var infoRange: Range<Int>?
    static let maxDepth = 64
    static let maxValues = 2_000_000

    public init(_ data: Data) { bytes = [UInt8](data) }

    public mutating func decode() throws -> BValue {
        pos = 0
        let v = try value(topLevelDict: true)
        return v
    }

    mutating func value(topLevelDict: Bool = false) throws -> BValue {
        guard pos < bytes.count else { throw BencodeError.unexpectedEnd }
        values += 1
        if values > Self.maxValues { throw BencodeError.tooLarge }
        let c = bytes[pos]
        switch c {
        case UInt8(ascii: "i"):
            pos += 1
            return .int(try integer(until: UInt8(ascii: "e")))
        case UInt8(ascii: "l"):
            pos += 1
            depth += 1
            defer { depth -= 1 }
            if depth > Self.maxDepth { throw BencodeError.tooDeep }
            var items: [BValue] = []
            while true {
                guard pos < bytes.count else { throw BencodeError.unexpectedEnd }
                if bytes[pos] == UInt8(ascii: "e") { pos += 1; break }
                items.append(try value())
            }
            return .list(items)
        case UInt8(ascii: "d"):
            pos += 1
            depth += 1
            defer { depth -= 1 }
            if depth > Self.maxDepth { throw BencodeError.tooDeep }
            var pairs: [(key: [UInt8], value: BValue)] = []
            while true {
                guard pos < bytes.count else { throw BencodeError.unexpectedEnd }
                if bytes[pos] == UInt8(ascii: "e") { pos += 1; break }
                guard case .bytes(let key) = try value() else { throw BencodeError.invalid("dictionary key", pos) }
                let start = pos
                let v = try value()
                if topLevelDict && depth == 1 && key == Array("info".utf8) { infoRange = start..<pos }
                pairs.append((key, v))
            }
            return .dict(pairs)
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            let length = try integer(until: UInt8(ascii: ":"))
            guard length >= 0, length <= Int64(bytes.count - pos) else { throw BencodeError.invalid("string length", pos) }
            let n = Int(length)
            defer { pos += n }
            return .bytes(Array(bytes[pos..<pos + n]))
        default:
            throw BencodeError.invalid("value", pos)
        }
    }

    mutating func integer(until terminator: UInt8) throws -> Int64 {
        let start = pos
        var negative = false
        if pos < bytes.count && bytes[pos] == UInt8(ascii: "-") { negative = true; pos += 1 }
        var value: Int64 = 0
        var digits = 0
        while pos < bytes.count && bytes[pos] != terminator {
            let d = bytes[pos]
            guard d >= 48 && d <= 57 else { throw BencodeError.invalid("integer", pos) }
            let (m, o1) = value.multipliedReportingOverflow(by: 10)
            let (a, o2) = m.addingReportingOverflow(Int64(d - 48))
            if o1 || o2 { throw BencodeError.invalid("integer (overflow)", start) }
            value = a
            digits += 1
            pos += 1
        }
        guard pos < bytes.count else { throw BencodeError.unexpectedEnd }
        guard digits > 0 else { throw BencodeError.invalid("integer", start) }
        pos += 1
        return negative ? -value : value
    }
}

/// BitTorrent metainfo (BEP 3, BEP 12 announce-list, BEP 19 web seeds, BEP 52 v2/hybrid).
public struct TorrentInfo: Sendable {
    public struct File: Sendable, Equatable {
        public let path: String
        public let length: Int64
        public let isPadding: Bool
    }

    public var name: String
    public var files: [File]
    /// Content size without BEP 47 padding files.
    public var totalSize: Int64
    public var pieceLength: Int64
    public var pieceCount: Int
    public var isPrivate: Bool
    public var trackers: [[String]]
    public var webSeeds: [String]
    public var createdBy: String?
    public var creationDate: Date?
    public var comment: String?
    public var metaVersion: Int
    public var hasV1: Bool
    public var infoHashV1: String?
    public var infoHashV2: String?
    public var filesTruncated: Bool

    public var paddingCount: Int { files.reduce(0) { $0 + ($1.isPadding ? 1 : 0) } }

    public var versionLabel: String {
        if metaVersion >= 2 { return hasV1 ? "v1 + v2 (hybrid)" : "v2" }
        return "v1"
    }

    /// Announce URLs with personal passkeys masked.
    public var shownTrackers: [[String]] { trackers.map { $0.map { Masking.maskURL($0, passkeys: true) } } }

    /// magnet:?xt=urn:btih:<sha1>&xt=urn:btmh:1220<sha256>&dn=<name>&tr=<tracker>...
    /// Trackers that carry a passkey are left out, so the link is safe to share.
    public var magnet: String {
        var parts: [String] = []
        if let h = infoHashV1 { parts.append("xt=urn:btih:\(h)") }
        if let h = infoHashV2 { parts.append("xt=urn:btmh:1220\(h)") }
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+?#"))
        parts.append("dn=" + (name.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""))
        for t in trackers.flatMap({ $0 }).filter({ Masking.maskURL($0, passkeys: true) == $0 }).prefix(10) {
            parts.append("tr=" + (t.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""))
        }
        return "magnet:?" + parts.joined(separator: "&")
    }

    public func describe() -> String {
        var out = "name=\(name) version=\(versionLabel) files=\(files.count - paddingCount)+\(paddingCount)pad total=\(totalSize) piece=\(pieceLength) pieces=\(pieceCount) private=\(isPrivate)\n"
        out += "btih=\(infoHashV1 ?? "-") btmh=\(infoHashV2 ?? "-")\n"
        out += "created_by=\(createdBy ?? "-") date=\(creationDate.map(DataFormat.date) ?? "-") comment=\(comment ?? "-")\n"
        for (i, tier) in shownTrackers.enumerated() { out += "tier \(i): \(tier.joined(separator: ", "))\n" }
        for w in webSeeds { out += "webseed \(Masking.maskURL(w, passkeys: true))\n" }
        for f in files { out += "file \(f.path) \(f.length)\(f.isPadding ? " pad" : "")\n" }
        out += "magnet=\(magnet)\n"
        return out
    }
}

public enum TorrentError: Error, CustomStringConvertible {
    case notATorrent(String)
    public var description: String {
        switch self { case .notATorrent(let why): return "not a torrent: \(why)" }
    }
}

public enum TorrentParser {
    public static let maxBytes: Int64 = 32 * 1024 * 1024
    public static let maxFiles = 20_000

    public static func load(_ url: URL) throws -> TorrentInfo {
        try parse(try FileReading.mapped(url, maxBytes: maxBytes))
    }

    public static func parse(_ data: Data) throws -> TorrentInfo {
        var decoder = BencodeDecoder(data)
        let root: BValue
        do { root = try decoder.decode() } catch { throw TorrentError.notATorrent(String(describing: error)) }
        guard let info = root["info"], case .dict = info, let range = decoder.infoRange else {
            throw TorrentError.notATorrent("no info dictionary")
        }
        let infoBytes = Data(data[data.startIndex + range.lowerBound..<data.startIndex + range.upperBound])
        let name = info["name.utf-8"]?.string ?? info["name"]?.string ?? "?"
        let metaVersion = Int(info["meta version"]?.int ?? 1)
        var files: [TorrentInfo.File] = []
        var truncated = false
        let hasV1 = info["pieces"] != nil
        if let list = info["files"]?.list {
            for f in list {
                if files.count >= maxFiles { truncated = true; break }
                let comps = (f["path.utf-8"]?.list ?? f["path"]?.list ?? []).compactMap(\.string)
                let attr = f["attr"]?.string ?? ""
                let isPad = attr.contains("p") || comps.first == ".pad"
                files.append(.init(path: comps.joined(separator: "/"), length: max(0, f["length"]?.int ?? 0), isPadding: isPad))
            }
        } else if let length = info["length"]?.int {
            files.append(.init(path: name, length: max(0, length), isPadding: false))
        } else if let tree = info["file tree"] {
            walkFileTree(tree, prefix: [], into: &files, truncated: &truncated)
        }
        var trackers: [[String]] = []
        if let tiers = root["announce-list"]?.list {
            for tier in tiers {
                let urls = (tier.list ?? []).compactMap(\.string).filter { !$0.isEmpty }
                if !urls.isEmpty { trackers.append(urls) }
            }
        }
        if trackers.isEmpty, let a = root["announce"]?.string, !a.isEmpty { trackers = [[a]] }
        var seeds: [String] = []
        if let s = root["url-list"]?.string { seeds = [s] } else if let l = root["url-list"]?.list { seeds = l.compactMap(\.string) }
        let pieceLength = info["piece length"]?.int ?? 0
        var pieceCount = 0
        if let n = info["pieces"]?.byteCount { pieceCount = n / 20 } else if pieceLength > 0 {
            // Divide first: file sizes up to Int64.max are valid bencode.
            let total = files.reduce(Int64(0)) { $0.addingClamped($1.length) }
            pieceCount = Int(clamping: total / pieceLength + (total % pieceLength == 0 ? 0 : 1))
        }
        let v1 = hasV1 ? Insecure.SHA1.hash(data: infoBytes).map { String(format: "%02x", $0) }.joined() : nil
        let v2 = metaVersion >= 2 ? SHA256.hash(data: infoBytes).map { String(format: "%02x", $0) }.joined() : nil
        return TorrentInfo(
            name: name, files: files, totalSize: files.reduce(Int64(0)) { $1.isPadding ? $0 : $0.addingClamped($1.length) }, pieceLength: pieceLength,
            pieceCount: pieceCount, isPrivate: info["private"]?.int == 1, trackers: trackers, webSeeds: seeds,
            createdBy: root["created by"]?.string, creationDate: root["creation date"]?.int.flatMap { (0...253_402_300_799).contains($0) ? Date(timeIntervalSince1970: TimeInterval($0)) : nil },
            comment: (root["comment.utf-8"]?.string ?? root["comment"]?.string).map { Masking.maskText($0, passkeys: true) }, metaVersion: metaVersion, hasV1: hasV1,
            infoHashV1: v1, infoHashV2: v2, filesTruncated: truncated)
    }

    /// BEP 52 file tree: {"dir": {"file.txt": {"": {"length": n, "pieces root": ...}}}}.
    static func walkFileTree(_ node: BValue, prefix: [String], into files: inout [TorrentInfo.File], truncated: inout Bool, depth: Int = 0) {
        guard case .dict(let pairs) = node, depth < 64 else { return }
        for (key, value) in pairs {
            if files.count >= maxFiles { truncated = true; return }
            let name = String(decoding: key, as: UTF8.self)
            if name.isEmpty {
                files.append(.init(path: prefix.joined(separator: "/"), length: max(0, value["length"]?.int ?? 0), isPadding: false))
            } else {
                walkFileTree(value, prefix: prefix + [name], into: &files, truncated: &truncated, depth: depth + 1)
            }
        }
    }
}
