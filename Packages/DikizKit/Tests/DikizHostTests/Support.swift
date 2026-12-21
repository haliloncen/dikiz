import AppKit
import Core
import Foundation
import XCTest

/// URL of a file in this test target's Fixtures folder (bundle copy, read-only).
func fixture(_ name: String) -> URL {
    Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent(name)
}

/// Source tree locations resolved from this file (goldens are written here, not into the bundle).
enum SourceTree {
    static let testsDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    static let goldenDir = testsDir.appendingPathComponent("Fixtures/golden")
    static let packageRoot = testsDir.deletingLastPathComponent().deletingLastPathComponent()
    static let repoRoot = packageRoot.deletingLastPathComponent().deletingLastPathComponent()
    static let appSources = repoRoot.appendingPathComponent("App/Sources")
    static let hostSources = packageRoot.appendingPathComponent("Sources/DikizHost")
}

/// A throwaway UserDefaults suite (never the real App Group). The suite name is an absolute path,
/// so CFPreferences keeps it in a temporary folder: a named suite would leave an empty plist in
/// ~/Library/Preferences, because cfprefsd writes it after `removePersistentDomain` returns.
final class TempDefaults {
    let dir: URL
    let name: String
    lazy var defaults: UserDefaults = UserDefaults(suiteName: name)!
    init() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-tests-prefs-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        name = dir.appendingPathComponent("works.halil.dikiz.tests").path
    }
    deinit {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: dir)
    }
}

/// Median of `runs` timings in milliseconds (after one warm-up call).
func medianMs(runs: Int = 7, _ body: () throws -> Void) rethrows -> Double {
    try body()
    var samples: [Double] = []
    for _ in 0..<runs {
        let t = DispatchTime.now().uptimeNanoseconds
        try body()
        samples.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1_000_000)
    }
    samples.sort()
    return samples[samples.count / 2]
}

/// Deterministic generator for fuzz loops (xorshift64*).
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state ^= state >> 12; state ^= state << 25; state ^= state >> 27
        return state &* 2685821657736338717
    }
}

/// Byte-level mutations: flips, truncation, insertion of junk, duplication.
func mutate(_ data: Data, rng: inout SeededRNG) -> Data {
    var bytes = [UInt8](data)
    guard !bytes.isEmpty else { return Data([UInt8.random(in: 0...255, using: &rng)]) }
    switch Int.random(in: 0..<6, using: &rng) {
    case 0:
        for _ in 0..<Int.random(in: 1...8, using: &rng) {
            let i = Int.random(in: 0..<bytes.count, using: &rng)
            bytes[i] ^= UInt8(1 << Int.random(in: 0..<8, using: &rng))
        }
    case 1: bytes = Array(bytes.prefix(Int.random(in: 0..<bytes.count, using: &rng)))
    case 2:
        let i = Int.random(in: 0...bytes.count, using: &rng)
        bytes.insert(contentsOf: (0..<Int.random(in: 1...64, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }, at: i)
    case 3: bytes += bytes.prefix(Int.random(in: 0..<bytes.count, using: &rng))
    case 4:
        let i = Int.random(in: 0..<bytes.count, using: &rng)
        bytes.insert(contentsOf: [UInt8](repeating: UInt8(ascii: "("), count: Int.random(in: 1...5000, using: &rng)), at: i)
    default:
        let i = Int.random(in: 0..<bytes.count, using: &rng)
        bytes[i] = [0, 9, 10, 13, 0x28, 0x29, 0xFF][Int.random(in: 0..<7, using: &rng)]
    }
    return Data(bytes)
}
