import Foundation

/// JSONSerialization behind a nesting check. Its own limit (512 levels) is too deep for the 512 KB
/// stack of a Swift concurrency or thumbnail thread: about 510 nested objects overflow it.
enum SafeJSON {
    /// Deeper than any real HAR, state, catalog or ARB file.
    static let maxDepth = 128

    static func object(with data: Data) throws -> Any {
        var data = data
        if usesWideCharacters(data) {
            // UTF-16/32 JSON: normalise, so the byte scan below sees every brace.
            guard let encoding = wideEncoding(data), let text = String(data: data, encoding: encoding) else { throw JSONDocError.invalid("unreadable text encoding") }
            data = Data((text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text).utf8)
        }
        guard depth(of: data, limit: maxDepth) <= maxDepth else { throw JSONDocError.invalid("nested deeper than \(maxDepth) levels") }
        return try JSONSerialization.jsonObject(with: data)
    }

    static func dictionary(with data: Data) throws -> [String: Any]? {
        try object(with: data) as? [String: Any]
    }

    /// Deepest `{`/`[` nesting outside strings; stops counting once `limit` is passed.
    static func depth(of data: Data, limit: Int = .max) -> Int {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int in
            var depth = 0, deepest = 0, inString = false
            var i = 0
            let n = raw.count
            while i < n {
                let c = raw[i]
                if inString {
                    if c == UInt8(ascii: "\\") { i += 1 } else if c == UInt8(ascii: "\"") { inString = false }
                } else if c == UInt8(ascii: "\"") {
                    inString = true
                } else if c == UInt8(ascii: "{") || c == UInt8(ascii: "[") {
                    depth += 1
                    if depth > deepest { deepest = depth; if deepest > limit { return deepest } }
                } else if c == UInt8(ascii: "}") || c == UInt8(ascii: "]") {
                    depth -= 1
                }
                i += 1
            }
            return deepest
        }
    }

    private static func usesWideCharacters(_ data: Data) -> Bool {
        let head = [UInt8](data.prefix(4))
        return head.contains(0) || head.starts(with: [0xFF, 0xFE]) || head.starts(with: [0xFE, 0xFF])
    }

    /// RFC 4627 §3: the zero bytes around the first (ASCII) character give the encoding.
    private static func wideEncoding(_ data: Data) -> String.Encoding? {
        let b = [UInt8](data.prefix(4))
        guard b.count == 4 else { return nil }
        if b.starts(with: [0xFF, 0xFE, 0, 0]) { return .utf32LittleEndian }
        if b.starts(with: [0, 0, 0xFE, 0xFF]) { return .utf32BigEndian }
        if b.starts(with: [0xFF, 0xFE]) { return .utf16LittleEndian }
        if b.starts(with: [0xFE, 0xFF]) { return .utf16BigEndian }
        switch (b[0] == 0, b[1] == 0, b[2] == 0, b[3] == 0) {
        case (true, true, true, false): return .utf32BigEndian
        case (false, true, true, true): return .utf32LittleEndian
        case (true, false, true, false): return .utf16BigEndian
        case (false, true, false, true): return .utf16LittleEndian
        default: return nil
        }
    }
}

/// Runs a parser on a thread with an 8 MB stack. Concurrency pool threads have 512 KB, and parsers
/// we do not control (CoreFoundation property lists, libxml2, SQLite) recurse too.
enum ParserThread {
    static let stackSize = 8 * 1024 * 1024

    static func run<T>(_ body: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            let thread = Thread { continuation.resume(returning: body()) }
            thread.stackSize = stackSize
            thread.qualityOfService = .userInitiated
            thread.name = "dikiz-data-parser"
            thread.start()
        }
    }
}

extension Int64 {
    /// Sum that stops at the largest value instead of trapping (sizes come from the file).
    func addingClamped(_ other: Int64) -> Int64 {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? (other > 0 ? .max : .min) : sum
    }
}

/// Display text of a decoded plist or JSON value. Containers become a type label: a small binary
/// plist can reference one array many times per level, so describing it could take gigabytes.
enum ScalarText {
    static func of(_ value: Any?) -> String {
        switch value {
        case nil, is NSNull: return ""
        case let s as String: return s
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return n.stringValue
        case let d as Date: return DataFormat.date(d)
        case let d as Data: return "\(L("Data")) (\(DataFormat.bytes(d.count)))"
        case let a as [Any]: return "\(L("Array")) (\(LF("%@ items", DataFormat.count(a.count))))"
        case let d as [String: Any]: return "\(L("Dictionary")) (\(LF("%@ items", DataFormat.count(d.count))))"
        default: return "?"
        }
    }
}
