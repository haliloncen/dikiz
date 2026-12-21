import Foundation

/// A `DIKIZ-HANDLED` / `DIKIZ-RESULT` line as the end-to-end tools (qlpreviews, qlthumbs) read it back
/// from the unified log, and the rule that ties it to one file.
///
/// Quick Look works in the background too (Finder windows, Spotlight, other thumbnails), so a marker that
/// arrives while a tool waits for file A may belong to file B. A HANDLED marker counts for a file only if
/// its `uti=` equals the file's type (or, when either type is unknown, its `ext=` equals the file's
/// extension). RESULT lines carry no type: they count only after a matching HANDLED of the same appex.
/// Markers do not name the file, so a background request for another file of the SAME type can still be
/// counted; measure with no Finder window showing files of that type.
public struct DikizMarker: Equatable, Sendable {
    public enum Kind: String, Sendable { case handled = "DIKIZ-HANDLED", result = "DIKIZ-RESULT" }

    public let kind: Kind
    /// RESULT only: "ok", "declined" or "error".
    public let verdict: String?
    /// key=value fields; `error` holds the rest of the line (it may contain spaces).
    public let fields: [String: String]

    public var appex: String? { fields["appex"] }
    /// "preview" or "thumbnail" (HANDLED only).
    public var point: String? { fields["kind"] }
    public var uti: String? { Self.usable(fields["uti"]) }
    public var ext: String? { Self.usable(fields["ext"])?.lowercased() }

    /// Parses the first DIKIZ-HANDLED or DIKIZ-RESULT marker in a log line (prefix, timestamp and process
    /// columns are skipped). Nil for anything else (other DIKIZ- lines, garbage).
    public init?(line: String) {
        guard let start = line.range(of: "DIKIZ-") else { return nil }
        var rest = Substring(line[start.lowerBound...])
        var kind: Kind?
        for k in [Kind.handled, .result] where rest.hasPrefix(k.rawValue) {
            let after = rest.dropFirst(k.rawValue.count)
            if after.isEmpty || after.first == " " { kind = k; rest = after }
        }
        guard let kind else { return nil }
        var fields: [String: String] = [:]
        if let err = rest.range(of: " error=") {
            fields["error"] = String(rest[err.upperBound...])
            rest = rest[..<err.lowerBound]
        }
        var verdict: String?
        for token in rest.split(separator: " ") {
            if let eq = token.firstIndex(of: "=") {
                let key = String(token[..<eq])
                if !key.isEmpty, fields[key] == nil { fields[key] = String(token[token.index(after: eq)...]) }
            } else if kind == .result, verdict == nil {
                verdict = String(token)
            }
        }
        self.kind = kind
        self.verdict = verdict
        self.fields = fields
    }

    /// The HANDLED marker was logged for a file with this type and extension.
    /// `fileUTI`: the file's type as the tool sees it (nil when unknown); `fileExtension`: its extension.
    public func belongs(toFileOfType fileUTI: String?, extension fileExtension: String) -> Bool {
        guard kind == .handled else { return false }
        let fileType = Self.usable(fileUTI)
        if let uti, let fileType { return uti == fileType }
        let fileExt = fileExtension.lowercased()
        guard let ext, !fileExt.isEmpty else { return false }
        return ext == fileExt
    }

    static func usable(_ s: String?) -> String? {
        guard let s, !s.isEmpty, s != "-", s != "<private>" else { return nil }
        return s
    }
}

/// Which of the markers seen while one file was being asked for belong to that file. The tool asks at the
/// start of the window, so the earliest match is taken: later markers (a background request, or `--settle`
/// keeping the window open) never change an attribution once it is made.
public struct MarkerAttribution: Equatable, Sendable {
    /// The first matching HANDLED marker (nil: Quick Look did not ask Dikiz for this file).
    public var handled: DikizMarker?
    /// The first RESULT of the same appex after that HANDLED marker.
    public var result: DikizMarker?
    /// Markers in the window of other types or of the other point (shown as other files' activity). Further
    /// HANDLED markers of this type and RESULTs of the same appex after the match are not counted here.
    public var ignored: Int

    /// `markers` in log order. `point`: "preview" or "thumbnail"; HANDLED markers of the other point never count.
    public static func attribute(_ markers: [DikizMarker], fileUTI: String?, fileExtension: String, point: String) -> MarkerAttribution {
        func isMine(_ m: DikizMarker) -> Bool {
            m.kind == .handled && (m.point == nil || m.point == point) && m.belongs(toFileOfType: fileUTI, extension: fileExtension)
        }
        guard let h = markers.firstIndex(where: isMine) else {
            return MarkerAttribution(handled: nil, result: nil, ignored: markers.count)
        }
        let handled = markers[h]
        let isResult = { (i: Int) in i > h && markers[i].kind == .result && markers[i].appex == handled.appex }
        let result = (h + 1 ..< markers.count).first(where: isResult).map { markers[$0] }
        let ignored = markers.indices.filter { !isMine(markers[$0]) && !isResult($0) }.count
        return MarkerAttribution(handled: handled, result: result, ignored: ignored)
    }

    /// Lines as logged (`log stream --style compact` or `log show` eventMessage) to markers; others dropped.
    public static func markers(fromLines lines: [String]) -> [DikizMarker] { lines.compactMap(DikizMarker.init(line:)) }
}
