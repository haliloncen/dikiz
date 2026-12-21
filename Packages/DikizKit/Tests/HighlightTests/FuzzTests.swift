import Foundation
import SecretSniff
import TextCore
import XCTest
@testable import Highlight

/// Deterministic PRNG so a failing mutation can be reproduced (seed + iteration).
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// Mutates bytes: flips, truncation, deletions, duplicated chunks, inserted tokens/garbage.
func mutate(_ data: Data, using rng: inout SplitMix64) -> Data {
    var b = [UInt8](data)
    let tokens: [[UInt8]] = ["\"", "'", "`", "/*", "*/", "{{", "}}", "<%", "\\", "\u{1b}[38;5;300m", "<<<EOF", "\"\"\"", "{", "}", "[", "(", "\r", "\0", "é", "<!--", "'''", "$(", "${"].map { Array($0.utf8) }
    for _ in 0..<(1 + Int(rng.next() % 4)) {
        if b.isEmpty { b = [0x41] }
        let i = Int(rng.next() % UInt64(b.count))
        switch rng.next() % 6 {
        case 0: b[i] = UInt8(truncatingIfNeeded: rng.next())
        case 1: b = Array(b.prefix(i))
        case 2: let n = min(b.count - i, 1 + Int(rng.next() % 40)); b.removeSubrange(i..<(i + n))
        case 3: let n = min(b.count - i, 1 + Int(rng.next() % 60)); let chunk = Array(b[i..<(i + n)]); for _ in 0..<(1 + rng.next() % 8) { b.insert(contentsOf: chunk, at: i) }
        case 4: b.insert(contentsOf: tokens[Int(rng.next() % UInt64(tokens.count))], at: i)
        default: b.insert(contentsOf: (0..<(1 + Int(rng.next() % 20))).map { _ in UInt8(truncatingIfNeeded: rng.next()) }, at: i)
        }
    }
    return Data(b)
}

/// Every fixture × 200 mutations goes through the whole pure pipeline (decode, detection,
/// summaries, pretty-print, wrapping, colouring, thumbnail text) without crashing, each run
/// under one second.
final class FuzzTests: XCTestCase {
    static let mutations = 200
    static let limit = 1.0

    private func runPipeline(_ data: Data, name: String) {
        guard let decoded = TextDecoding.decode(data) else { return }
        let doc = CodeDocument.prepare(decoded: decoded, fileName: name, isLog: name.hasSuffix(".out"))
        let prepared = CodePreview.prepare(doc, palette: CodePalette(mode: .light))
        let runs = prepared.colourer.runs(lines: 0..<prepared.index.count)
        let length = (doc.text as NSString).length
        for r in runs + prepared.overlays { precondition(NSMaxRange(r.range) <= length, "run outside text") }
        if name.hasSuffix(".env") { _ = EnvMasking.keysOnly(decoded.text) }
    }

    private func fuzz(_ names: [String]) throws {
        for name in names {
            let original = try Data(contentsOf: fixture(name))
            var rng = SplitMix64(name.utf8.reduce(17) { $0 &* 31 &+ UInt64($1) })
            var slowest = 0.0
            for i in 0..<Self.mutations {
                let data = mutate(original, using: &rng)
                let t0 = Date()
                runPipeline(data, name: name)
                let dt = Date().timeIntervalSince(t0)
                slowest = max(slowest, dt)
                XCTAssertLessThan(dt, Self.limit, "\(name) mutation \(i) took \(dt) s")
            }
            print("FUZZ \(name): \(Self.mutations) mutations, slowest \(String(format: "%.1f", slowest * 1000)) ms")
        }
    }

    // Split so a hang is easy to locate.
    func testFuzzA() throws { try fuzz(Array(allFixtures.prefix(allFixtures.count / 3))) }
    func testFuzzB() throws { try fuzz(Array(allFixtures.dropFirst(allFixtures.count / 3).prefix(allFixtures.count / 3))) }
    func testFuzzC() throws { try fuzz(Array(allFixtures.dropFirst(2 * (allFixtures.count / 3)))) }

    /// One endless line through everything that runs before the first screen.
    func testEndlessLineFirstScreen() {
        let cases: [(String, [String])] = [
            ("a.tex", ["\\section{", "\\section["]), ("a.js", ["{", "`${", "/", "a,"]), ("a.css", ["{", "a:#fff", "#{"]), ("a.ts", ["("]),
            ("a.json", ["{", "\""]), ("a.xml", ["<a "]), ("a.yaml", ["[", "- ", "a: ", "'"]), ("a.diff", ["+"]), ("a.map", ["{"]),
            ("a.jsonl", ["{"]), ("a.bib", ["@a{"]), ("a.scad", ["/* ["]), ("a.tscn", ["[node "]), ("a.log", ["\u{1b}["]), (".env", ["A=\"", "# A="]),
            ("wg.conf", ["[Interface]"]), ("Gemfile.lock", ["  "]), ("yarn.lock", ["a@"]), ("a.html", ["<"]), ("a.swift", ["\"\\("]), ("a.ps1", ["@\""]),
        ]
        for (name, tokens) in cases {
            for token in tokens {
                let data = Data(String(repeating: token, count: (1 << 20) / token.utf8.count).utf8)
                let t0 = Date()
                guard let decoded = TextDecoding.decode(data) else { return XCTFail(name) }
                _ = CodePreview.prepare(CodeDocument.prepare(decoded: decoded, fileName: name, isLog: name.hasSuffix(".log")), palette: CodePalette(mode: .light))
                let dt = Date().timeIntervalSince(t0)
                print("ENDLESS preview \(name) «\(token.debugDescription)»: \(String(format: "%.0f", dt * 1000)) ms")
                XCTAssertLessThan(dt, Self.limit, "\(name): one 1 MB line of \(token.debugDescription)")
            }
        }
    }

    /// Garbage bytes under every known file name never crash detection or colouring.
    func testGarbageUnderEveryName() {
        var rng = SplitMix64(99)
        for name in allFixtures + ["x.unknown", "README", ".env"] {
            let garbage = Data((0..<4_096).map { _ in UInt8(truncatingIfNeeded: rng.next() % 96 + 32) })
            let t0 = Date()
            runPipeline(garbage, name: name)
            XCTAssertLessThan(Date().timeIntervalSince(t0), Self.limit, name)
        }
    }
}
