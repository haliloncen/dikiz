import Foundation
import XCTest
@testable import SecretSniff

/// Random documents: nested mappings and lists with secrets in known places, written as block
/// YAML, flow YAML or JSON, with every style of scalar and every line break. What must be hidden
/// starts with FAKE, what must stay readable starts with KEEP. The seeds are fixed.
final class MaskingRandomTests: XCTestCase {
    indirect enum Node {
        case text(String)
        case number(Int)
        case map([(String, Node)])
        case list([Node])
    }

    final class Writer {
        private var rng: SplitMix
        private var count = 0
        init(seed: UInt64) { rng = SplitMix(seed: seed) }

        func below(_ n: Int) -> Int { rng.next(n) }

        func pick<T>(_ options: [T]) -> T { options[below(options.count)] }
        func chance(_ percent: Int) -> Bool { below(100) < percent }

        func word(_ prefix: String) -> Node {
            count += 1
            let tail = pick(["", "x9", "/a+b==", " two words", ": colon", " #hash", "'q", "\"d", "{b}", ",c", "\\n", "%", "=e=", "&h", "é", "-", "]", " | "])
            return .text("\(prefix)\(count)\(tail)")
        }

        // MARK: Documents

        func secretObject() -> Node {
            var data: [(String, Node)] = []
            for key in ["username", "url", "tls.crt", "name", "type", "kind", "value", "data"] where chance(35) { data.append((key, word("FAKE"))) }
            if data.isEmpty { data = [("username", word("FAKE"))] }
            return .map(shuffled([("apiVersion", .text("v1")), ("kind", .text("Secret")), ("metadata", .map([("name", .text("KEEP"))])),
                                  (pick(["data", "stringData"]), .map(data))]))
        }

        func node(_ depth: Int) -> Node {
            var map: [(String, Node)] = []
            func add(_ key: String, _ value: Node) { if !map.contains(where: { $0.0 == key }) { map.append((key, value)) } }
            for _ in 0...below(4) {
                switch below(9) {
                case 0, 1: add(pick(["password", "db_password", "apiKey", "api-key", "client_secret", "access_token", "passphrase"]), word("FAKE"))
                case 2: add(pick(["host", "region", "level", "username"]), word("KEEP"))
                case 3: add("port", .number(8080))
                case 4:
                    add("env", .list([.map(shuffled([("name", .text("DB_PASSWORD")), ("value", word("FAKE"))])),
                                      .map(shuffled([("name", .text("LOG_LEVEL")), ("value", word("KEEP"))]))]))
                case 5: add(pick(["passwords", "secrets"]), chance(50) ? .list([word("FAKE"), word("FAKE")]) : .map([("admin", word("FAKE")), ("root", .list([word("FAKE")]))]))
                case 6: add("manifest", secretObject())
                case 7: add("items", .list([secretObject(), .map([("kind", .text("ConfigMap")), ("data", .map([("level", word("KEEP"))]))])]))
                default: if depth > 0 { add(pick(["a", "server", "x y"]), chance(50) ? node(depth - 1) : .list([node(depth - 1), node(depth - 1)])) }
                }
            }
            return map.isEmpty ? .map([("a", .number(1))]) : .map(map)
        }

        func shuffled(_ a: [(String, Node)]) -> [(String, Node)] {
            var a = a
            for i in a.indices.dropFirst().reversed() { a.swapAt(i, below(i + 1)) }
            return a
        }

        // MARK: Text

        func json(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }

        /// JSON, or YAML in flow style with bare and single-quoted text.
        func flow(_ node: Node, yaml: Bool) -> String {
            let gap = pick(["", " ", "\n  "])
            func plainKey(_ k: String) -> String { yaml ? k : json(k) }
            switch node {
            case .number(let n): return String(n)
            case .text(let s): return yaml && chance(50) ? "'" + s.replacingOccurrences(of: "'", with: "''") + "'" : json(s)
            case .map(let m): return "{" + m.map { "\(gap)\(plainKey($0.0)): \(flow($0.1, yaml: yaml))" }.joined(separator: ",") + gap + "}"
            case .list(let l): return "[" + l.map { gap + flow($0, yaml: yaml) }.joined(separator: ",") + gap + "]"
            }
        }

        /// What follows `key:` or `-` in block style.
        func block(_ node: Node, indent: Int) -> String {
            let pad = String(repeating: " ", count: indent), deeper = indent + pick([1, 2, 4])
            switch node {
            case .number(let n): return " \(n)\n"
            case .text(let s):
                switch below(6) {
                case 0 where !s.contains(": ") && !s.contains(" #"), 1 where !s.contains(": ") && !s.contains(" #"): return " \(s)\n"
                case 2: return " '" + s.replacingOccurrences(of: "'", with: "''") + "' # note\n"
                case 3 where s.contains("KEEP") || s.contains("FAKE"): return " |\n\(pad)   \(s)\n\n\(pad)   \(s)\n"
                case 3: return " >-\n\(pad)   \(s)\n"                        // `kind`, `apiVersion`: one line
                case 4: return "\n\(pad)   \(json(s))\n"
                default: return " \(json(s))\n"
                }
            case .map(let m):
                if chance(12) { return " " + flow(node, yaml: true).replacingOccurrences(of: "\n", with: "\n\(pad)  ") + "\n" }
                let inner = String(repeating: " ", count: deeper)
                return "\n" + m.map { "\(inner)\(chance(15) ? json($0.0) : $0.0):" + block($0.1, indent: deeper) }.joined()
            case .list(let l):
                // A list may stand at the column of its key.
                let column = chance(40) ? indent : deeper, inner = String(repeating: " ", count: column)
                return "\n" + l.map { "\(inner)-" + block($0, indent: column) }.joined()
            }
        }

        func document(_ node: Node) -> String {
            guard case .map(let m) = node else { return "" }
            return m.map { "\($0.0):" + block($0.1, indent: 0) }.joined()
        }
    }

    func testRandomDocuments() {
        for seed in 0..<900 as Range<UInt64> {
            let w = Writer(seed: seed &* 7_919 &+ 11)
            let node = seed % 3 == 0 ? Node.map([("apiVersion", .text("v1")), ("items", .list([w.secretObject(), w.node(1), w.secretObject()])), ("kind", .text("List"))]) : w.node(3)
            let isJSON = seed % 4 == 3
            let text = (isJSON ? w.flow(node, yaml: false) + "\n" : (seed % 5 == 0 ? "---\n" : "") + w.document(node)
                + (seed % 7 == 0 ? "---\n" + w.document(w.secretObject()) : ""))
                .replacingOccurrences(of: "\n", with: ["\n", "\r\n", "\r"][Int(seed % 11 % 3)])
            let shown = TextMasking.mask(text, fileName: isJSON ? "a.json" : "a.yaml", languageID: isJSON ? "json" : "yaml")?.text ?? text
            func count(_ s: String, _ word: String) -> Int { s.components(separatedBy: word).count - 1 }
            XCTAssertEqual(count(shown, "FAKE"), 0, "seed \(seed)\n\(text)\n=>\n\(shown)")
            XCTAssertEqual(count(shown, "KEEP"), count(text, "KEEP"), "seed \(seed)\n\(text)\n=>\n\(shown)")
            XCTAssertEqual(shown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count,
                           text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count, "seed \(seed)")
        }
    }
}
