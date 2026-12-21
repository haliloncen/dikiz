import Core
import Foundation

/// One HTTP request/response pair of a HAR file. Table columns are masked when the file is read;
/// headers, query and cookies are masked when they are asked for (one selected row at a time),
/// because masking them for thousands of requests takes seconds.
public struct HAREntry: Sendable {
    public var method: String
    public var url: String          // masked query
    public var host: String
    public var path: String         // path + masked query
    public var status: Int
    public var statusText: String
    public var mimeType: String
    public var size: Int64          // response body size (content.size, else bodySize), -1 unknown
    public var time: Double         // total ms, -1 unknown
    public var startOffset: Double  // ms after the first request
    /// Unmasked JSON, private to this file: everything that leaves it goes through `Masking`.
    fileprivate let raw: HARRawEntry

    public var requestHeaders: [(String, String)] { HARReader.headers(raw.request["headers"]) }
    public var responseHeaders: [(String, String)] { HARReader.headers(raw.response["headers"]) }
    public var query: [(String, String)] { HARReader.query(raw.request) }
    public var cookies: [(String, String)] { HARReader.cookies(raw.request) + HARReader.cookies(raw.response) }
    public var postSummary: String? { HARReader.postSummary(raw.request) }
}

/// Immutable JSON dictionaries of one entry (never written after parsing).
private final class HARRawEntry: @unchecked Sendable {
    let request: [String: Any]
    let response: [String: Any]
    init(request: [String: Any], response: [String: Any]) { self.request = request; self.response = response }
}

/// What the thumbnail shows: no headers, cookies or query masking.
public struct HARSummary: Sendable {
    public var requests: Int
    /// Hosts with their request counts, most used first.
    public var hosts: [(String, Int)]
    public var totalBytes: Int64
    public var span: Double
    /// False when the time budget ended before every request was read.
    public var complete: Bool
}

public struct HARDocument: Sendable {
    public var version: String
    public var creator: String
    public var browser: String?
    public var pageCount: Int
    public var entries: [HAREntry]
    public var totalEntries: Int
    public var totalBytes: Int64
    /// Span from the first request start to the last response end (ms).
    public var span: Double
    /// True when the time budget ended before every request was read.
    public var partial: Bool = false

    public func describe() -> String {
        func whole(_ ms: Double) -> String { String(format: "%.0f", ms.rounded(.towardZero)) }
        var out = "version=\(version) creator=\(creator) pages=\(pageCount) entries=\(totalEntries) span=\(whole(span))\n"
        for e in entries {
            out += "\(e.method) \(e.status) \(e.host) \(e.path) \(e.mimeType) size=\(e.size) time=\(whole(e.time)) start=\(whole(e.startOffset))\n"
            for (k, v) in e.requestHeaders { out += "  > \(k): \(v)\n" }
            for (k, v) in e.responseHeaders { out += "  < \(k): \(v)\n" }
            for (k, v) in e.cookies { out += "  cookie \(k)=\(v)\n" }
            for (k, v) in e.query { out += "  ? \(k)=\(v)\n" }
            if let p = e.postSummary { out += "  post \(p)\n" }
        }
        return out
    }
}

public enum JSONDocError: Error, CustomStringConvertible {
    case tooLarge(Int64)
    case invalid(String)
    public var description: String {
        switch self {
        case .tooLarge(let n): return "too large (\(n) bytes)"
        case .invalid(let why): return why
        }
    }
}

/// HAR 1.2 reader. Cookies, Authorization-like headers and secret-looking values are masked
/// here, so the view never sees them. Bodies (postData.text, content.text) are never shown.
public enum HARReader {
    public static let maxBytes: Int64 = 48 * 1024 * 1024
    public static let maxEntries = 5_000

    static let alwaysMaskedHeaders: Set<String> = [
        "authorization", "proxy-authorization", "cookie", "set-cookie", "x-api-key", "x-auth-token",
        "x-csrf-token", "x-xsrf-token", "x-amz-security-token", "x-goog-api-key", "api-key", "x-access-token",
    ]

    public static func load(_ url: URL, deadline: Date = .distantFuture) throws -> HARDocument {
        try parse(try read(url), deadline: deadline)
    }

    private static func read(_ url: URL) throws -> Data {
        let size = FileReading.size(of: url) ?? 0
        if size > maxBytes { throw JSONDocError.tooLarge(size) }
        return try FileReading.mapped(url, maxBytes: maxBytes)
    }

    private static func log(in data: Data) throws -> [String: Any] {
        let root: [String: Any]?
        do { root = try SafeJSON.dictionary(with: data) } catch let error as JSONDocError { throw error } catch {
            throw JSONDocError.invalid("not valid JSON")
        }
        guard let log = root?["log"] as? [String: Any] else { throw JSONDocError.invalid("not a HAR file (no \"log\" object)") }
        return log
    }

    public static func parse(_ data: Data, deadline: Date = .distantFuture) throws -> HARDocument {
        let log = try log(in: data)
        func tool(_ key: String) -> String? {
            (log[key] as? [String: Any]).map { "\($0["name"] as? String ?? "?") \($0["version"] as? String ?? "")".trimmingCharacters(in: .whitespaces) }
        }
        let rawEntries = log["entries"] as? [Any] ?? []
        var entries: [HAREntry] = []
        entries.reserveCapacity(min(rawEntries.count, maxEntries))
        var starts: [Date?] = []
        var partial = false
        for (i, raw) in rawEntries.prefix(maxEntries).enumerated() {
            if i & 63 == 63 && Date() > deadline { partial = true; break }
            guard let e = raw as? [String: Any] else { continue }
            entries.append(entry(e))
            starts.append((e["startedDateTime"] as? String).flatMap(parseDate))
        }
        // Start offsets relative to the earliest request.
        let first = starts.lazy.compactMap { $0 }.min()
        var span = 0.0
        for i in entries.indices {
            if let f = first, let s = starts[i] { entries[i].startOffset = s.timeIntervalSince(f) * 1000 }
            span = max(span, entries[i].startOffset + max(0, entries[i].time))
        }
        return HARDocument(version: log["version"] as? String ?? "?", creator: tool("creator") ?? "?", browser: tool("browser"),
                           pageCount: (log["pages"] as? [Any])?.count ?? 0, entries: entries, totalEntries: rawEntries.count,
                           totalBytes: entries.reduce(Int64(0)) { $0.addingClamped(max(0, $1.size)) }, span: span, partial: partial)
    }

    /// Host, size and time of every request, nothing else (thumbnail).
    public static func summary(_ url: URL, deadline: Date = .distantFuture) throws -> HARSummary {
        let rawEntries = try log(in: try read(url))["entries"] as? [Any] ?? []
        var hosts: [String: Int] = [:]
        var bytes: Int64 = 0
        var first: Date?
        var last: Date?
        var longest = 0.0
        var complete = true
        for (i, raw) in rawEntries.enumerated() {
            if i & 63 == 63 && Date() > deadline { complete = false; break }
            guard let e = raw as? [String: Any] else { continue }
            let host = hostAndPath(Masking.maskUserinfo((e["request"] as? [String: Any])?["url"] as? String ?? "")).host
            if !host.isEmpty { hosts[host, default: 0] += 1 }
            bytes = bytes.addingClamped(max(0, responseSize(e["response"] as? [String: Any] ?? [:])))
            let time = max(0, milliseconds(e["time"]))
            if let start = (e["startedDateTime"] as? String).flatMap(parseDate) {
                let end = start.addingTimeInterval(time / 1000)
                first = first.map { min($0, start) } ?? start
                last = last.map { max($0, end) } ?? end
            } else { longest = max(longest, time) }
        }
        let span = first.flatMap { f in last.map { $0.timeIntervalSince(f) * 1000 } } ?? 0
        return HARSummary(requests: rawEntries.count, hosts: hosts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { ($0.key, $0.value) },
                          totalBytes: bytes, span: max(span, longest), complete: complete)
    }

    static func entry(_ e: [String: Any]) -> HAREntry {
        let req = e["request"] as? [String: Any] ?? [:]
        let res = e["response"] as? [String: Any] ?? [:]
        let masked = Masking.maskURL(req["url"] as? String ?? "")
        let (host, path) = hostAndPath(masked)
        var mime = (res["content"] as? [String: Any])?["mimeType"] as? String ?? ""
        if let semi = mime.firstIndex(of: ";") { mime = String(mime[..<semi]) }
        return HAREntry(
            method: req["method"] as? String ?? "?", url: masked, host: host, path: path,
            status: Int(clamping: int64(res["status"]) ?? 0), statusText: res["statusText"] as? String ?? "",
            mimeType: mime, size: responseSize(res), time: milliseconds(e["time"]), startOffset: 0,
            raw: HARRawEntry(request: req, response: res))
    }

    /// Host (without credentials) and the rest of an already masked URL.
    static func hostAndPath(_ url: String) -> (host: String, path: String) {
        guard let scheme = url.range(of: "://") else { return ("", url) }
        let rest = url[scheme.upperBound...]
        let end = rest.firstIndex { $0 == "/" || $0 == "?" || $0 == "#" } ?? rest.endIndex
        var host = rest[..<end]
        if let at = host.lastIndex(of: "@") { host = host[host.index(after: at)...] }
        return (String(host), end == rest.endIndex ? "/" : String(rest[end...]))
    }

    static func responseSize(_ response: [String: Any]) -> Int64 {
        let size = int64((response["content"] as? [String: Any])?["size"]) ?? -1
        return size < 0 ? (int64(response["bodySize"]) ?? -1) : size
    }

    static func cookies(_ message: [String: Any]) -> [(String, String)] {
        (message["cookies"] as? [Any] ?? []).compactMap { c in
            guard let c = c as? [String: Any] else { return nil }
            return (c["name"] as? String ?? "?", Masking.masked(c["value"] as? String ?? ""))
        }
    }

    static func query(_ request: [String: Any]) -> [(String, String)] {
        (request["queryString"] as? [Any] ?? []).compactMap { q in
            guard let q = q as? [String: Any] else { return nil }
            let name = q["name"] as? String ?? "?"
            return (name, DataFormat.cell(Masking.displayParameter(name: name, value: q["value"] as? String ?? ""), max: 1000))
        }
    }

    static func postSummary(_ request: [String: Any]) -> String? {
        guard let p = request["postData"] as? [String: Any] else { return nil }
        return "\(p["mimeType"] as? String ?? "?") · \(DataFormat.bytes((p["text"] as? String ?? "").utf8.count))"
    }

    static func headers(_ raw: Any?) -> [(String, String)] {
        (raw as? [Any] ?? []).compactMap { h in
            guard let h = h as? [String: Any] else { return nil }
            let name = h["name"] as? String ?? "?"
            let value = h["value"] as? String ?? ""
            if alwaysMaskedHeaders.contains(name.lowercased()) || Masking.isSecretName(name) { return (name, Masking.masked(value)) }
            // Location, Link, Referer ... may carry credentials in an absolute or relative URL.
            return (name, DataFormat.cell(Masking.maskString(value), max: 1000))
        }
    }

    static func int64(_ v: Any?) -> Int64? {
        if let n = v as? NSNumber { return n.int64Value }
        if let s = v as? String { return Int64(s) }
        return nil
    }

    static func double(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    /// A duration the waterfall can draw: -1 when unknown, at most about 30 years.
    static func milliseconds(_ v: Any?) -> Double {
        guard let d = double(v), d.isFinite else { return -1 }
        return min(d, 1e12)
    }

    // Creating a formatter costs about 0.1 ms, so one pair is shared (ISO8601DateFormatter is thread-safe).
    private nonisolated(unsafe) static let withFraction = formatter([.withInternetDateTime, .withFractionalSeconds])
    private nonisolated(unsafe) static let withoutFraction = formatter([.withInternetDateTime])
    private static func formatter(_ options: ISO8601DateFormatter.Options) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = options
        return f
    }

    static func parseDate(_ s: String) -> Date? {
        withFraction.date(from: s) ?? withoutFraction.date(from: s)
    }

    /// Cheap request count for files too large to parse.
    public static func approximateEntryCount(_ url: URL, maxBytes: Int = 256 * 1024 * 1024) -> Int {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? handle.close() }
        let needle = Array("\"request\"".utf8)
        var count = 0, read = 0
        var carry = Data()
        while read < maxBytes, let chunk = try? handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            read += chunk.count
            let bytes = carry + chunk
            bytes.withUnsafeBytes { raw in
                guard var p = raw.baseAddress else { return }
                let end = p + raw.count
                while let hit = memmem(p, end - p, needle, needle.count) {
                    count += 1
                    p = UnsafeRawPointer(hit) + needle.count
                }
            }
            carry = Data(bytes.suffix(needle.count - 1))
        }
        return count
    }
}

/// Terraform state (v4, with a v3 fallback). Sensitive outputs and secret-looking values are masked.
public struct TFState: Sendable {
    public struct Resource: Sendable {
        public var address: String
        public var mode: String
        public var type: String
        public var provider: String
        public var instances: Int
        public var id: String
    }

    public struct Output: Sendable {
        public var name: String
        public var type: String
        public var value: String
        public var sensitive: Bool
    }

    public var version: Int
    public var terraformVersion: String
    public var serial: Int
    public var lineage: String
    public var resources: [Resource]
    public var outputs: [Output]

    public func describe() -> String {
        var out = "version=\(version) terraform=\(terraformVersion) serial=\(serial) lineage=\(lineage) resources=\(resources.count) outputs=\(outputs.count)\n"
        for r in resources { out += "\(r.address) mode=\(r.mode) provider=\(r.provider) instances=\(r.instances) id=\(r.id)\n" }
        for o in outputs { out += "output \(o.name) [\(o.type)]\(o.sensitive ? " sensitive" : "") = \(o.value)\n" }
        return out
    }
}

public enum TFStateReader {
    public static let maxBytes: Int64 = 48 * 1024 * 1024

    public static func load(_ url: URL) throws -> TFState {
        let size = FileReading.size(of: url) ?? 0
        if size > maxBytes { throw JSONDocError.tooLarge(size) }
        return try parse(try FileReading.mapped(url, maxBytes: maxBytes))
    }

    public static func parse(_ data: Data) throws -> TFState {
        let parsed: [String: Any]?
        do { parsed = try SafeJSON.dictionary(with: data) } catch let error as JSONDocError { throw error } catch {
            throw JSONDocError.invalid("not valid JSON")
        }
        guard let root = parsed else { throw JSONDocError.invalid("not a JSON object") }
        guard root["version"] != nil, root["resources"] != nil || root["modules"] != nil || root["outputs"] != nil else {
            throw JSONDocError.invalid("not a Terraform state (no version/resources)")
        }
        let version = (root["version"] as? NSNumber)?.intValue ?? 0
        var resources: [TFState.Resource] = []
        var outputs: [TFState.Output] = []
        if let list = root["resources"] as? [Any] {
            for raw in list.prefix(20_000) {
                guard let r = raw as? [String: Any] else { continue }
                let mode = r["mode"] as? String ?? "managed"
                let type = r["type"] as? String ?? "?"
                let name = r["name"] as? String ?? "?"
                var address = (mode == "data" ? "data." : "") + "\(type).\(name)"
                if let module = r["module"] as? String, !module.isEmpty { address = "\(module).\(address)" }
                let instances = r["instances"] as? [Any] ?? []
                let firstAttrs = (instances.first as? [String: Any])?["attributes"] as? [String: Any]
                resources.append(TFState.Resource(address: address, mode: mode, type: type, provider: shortProvider(r["provider"] as? String ?? ""),
                                          instances: instances.count, id: shownID(firstAttrs?["id"], type: type)))
            }
        } else if let modules = root["modules"] as? [Any] {
            // State v3: modules[].resources{"type.name": {type, primary: {id}}}.
            for raw in modules {
                guard let m = raw as? [String: Any] else { continue }
                let path = (m["path"] as? [String] ?? ["root"]).dropFirst().map { "module.\($0)" }.joined(separator: ".")
                for (key, value) in (m["resources"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
                    let r = value as? [String: Any] ?? [:]
                    let type = r["type"] as? String ?? "?"
                    resources.append(TFState.Resource(address: path.isEmpty ? key : "\(path).\(key)", mode: key.hasPrefix("data.") ? "data" : "managed",
                                              type: type, provider: shortProvider(r["provider"] as? String ?? ""),
                                              instances: 1, id: shownID((r["primary"] as? [String: Any])?["id"], type: type)))
                }
                if outputs.isEmpty, let outs = m["outputs"] as? [String: Any] { outputs = parseOutputs(outs) }
            }
        }
        if let outs = root["outputs"] as? [String: Any] { outputs = parseOutputs(outs) }
        return TFState(version: version, terraformVersion: root["terraform_version"] as? String ?? "?",
                       serial: (root["serial"] as? NSNumber)?.intValue ?? 0, lineage: root["lineage"] as? String ?? "",
                       resources: resources, outputs: outputs)
    }

    /// Resources whose `id` is the generated secret itself.
    static let secretIDTypes: Set<String> = ["random_string", "random_password", "random_bytes", "vault_token"]

    static func shownID(_ raw: Any?, type: String) -> String {
        let id = ScalarText.of(raw)
        // random_password writes the literal "none".
        if secretIDTypes.contains(type), id != "none" { return Masking.masked(id) }
        return DataFormat.cell(Masking.maskString(id), max: 1000)
    }

    static func parseOutputs(_ outs: [String: Any]) -> [TFState.Output] {
        outs.keys.sorted().map { name in
            let o = outs[name] as? [String: Any] ?? [:]
            let sensitive = (o["sensitive"] as? Bool) ?? false
            let value = o["value"]
            var type = "?"
            if let t = o["type"] { type = typeName(t) }
            let secret = sensitive || Masking.isSecretName(name) || containsSecretLeaf(value)
            let shown = secret ? Masking.masked(value.map(compactJSON) ?? "") : DataFormat.cell(value.map { compactJSON(maskLeaves($0)) } ?? "", max: 300)
            return TFState.Output(name: name, type: type, value: shown, sensitive: sensitive)
        }
    }

    /// True if any string inside a nested output value looks like a credential.
    static func containsSecretLeaf(_ value: Any?) -> Bool {
        switch value {
        case let s as String: return Masking.looksSecretValue(s) || SecretGuard.containsSecret(s)
        case let a as [Any]: return a.contains { containsSecretLeaf($0) }
        case let d as [String: Any]: return d.contains { Masking.isSecretName($0.key) || containsSecretLeaf($0.value) }
        default: return false
        }
    }

    /// The value with credentials inside its strings masked (connection strings, URLs with a login).
    static func maskLeaves(_ value: Any) -> Any {
        switch value {
        case let s as String: return Masking.maskString(s)
        case let a as [Any]: return a.map(maskLeaves)
        case let d as [String: Any]: return d.mapValues(maskLeaves)
        default: return value
        }
    }

    /// Terraform type constraint as text: "string", ["list","number"] -> "list(number)", ["object",{...}] -> "object".
    static func typeName(_ t: Any) -> String {
        if let s = t as? String { return s }
        if let a = t as? [Any], let kind = a.first as? String {
            if kind == "object" || kind == "tuple" { return kind }
            if a.count > 1 { return "\(kind)(\(typeName(a[1])))" }
            return kind
        }
        return "?"
    }

    static func compactJSON(_ v: Any) -> String {
        if let s = v as? String { return s }
        if JSONSerialization.isValidJSONObject(v), let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .fragmentsAllowed]) {
            return String(decoding: d, as: UTF8.self)
        }
        if let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed]) { return String(decoding: d, as: UTF8.self) }
        return "\(v)"
    }

    /// `provider["registry.terraform.io/hashicorp/aws"]` -> `hashicorp/aws`.
    static func shortProvider(_ p: String) -> String {
        var s = p
        if let open = s.firstIndex(of: "\""), let close = s.lastIndex(of: "\""), open < close {
            s = String(s[s.index(after: open)..<close])
        }
        if s.hasPrefix("registry.terraform.io/") { s = String(s.dropFirst("registry.terraform.io/".count)) }
        if s.hasPrefix("provider.") { s = String(s.dropFirst("provider.".count)) }
        return s
    }
}
