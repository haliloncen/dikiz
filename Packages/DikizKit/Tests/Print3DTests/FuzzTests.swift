import AppKit
import Core
import RenderKit
import XCTest
@testable import Print3D

/// Mutation fuzzing: every fixture, at least 200 deterministic mutations, no crash, each case < 1 s.
/// `DIKIZ_FUZZ_ITER` / `DIKIZ_FUZZ_SEED` widen a local run. A crash leaves the failing input in the
/// temp directory (`print3d-fuzz-last`), because a trap ends the test process.
final class FuzzTests: XCTestCase {
    struct RNG: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 {
            s &+= 0x9E37_79B9_7F4A_7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    static let nasty: [[UInt8]] = [[0xFF, 0xFF, 0xFF, 0xFF], [0xFF, 0xFF, 0xFF, 0x7F], [0, 0, 0, 0x80], [0, 0, 0, 0], Array("1e999".utf8), Array("-1".utf8),
                                   Array("nan".utf8), Array("99999999999999999999".utf8), Array("\"".utf8), Array("<".utf8), [0], Array("\n".utf8)]

    static let numbers = ["1e30", "-1e30", "1e-30", "99999999999999999999", "-9223372036854775808", "9223372036854775807", "4294967296", "-1", "0", "1e308", "0.0000001"].map { Array($0.utf8) }

    static func mutate(_ data: Data, _ rng: inout RNG) -> Data {
        var b = [UInt8](data)
        guard !b.isEmpty else { return data }
        for _ in 0..<Int.random(in: 1...8, using: &rng) {
            guard !b.isEmpty else { break }
            let i = Int.random(in: 0..<b.count, using: &rng)
            switch Int.random(in: 0..<10, using: &rng) {
            case 0: b[i] = UInt8.random(in: 0...255, using: &rng)
            case 1: b[i] ^= 1 << UInt8.random(in: 0..<8, using: &rng)
            case 2: b.removeLast(min(b.count - 1, Int.random(in: 0...b.count / 2, using: &rng)))
            case 3:
                let n = nasty.randomElement(using: &rng)!
                for (k, v) in n.enumerated() where i + k < b.count { b[i + k] = v }
            case 4: b.insert(contentsOf: nasty.randomElement(using: &rng)!, at: i)
            case 5: b.removeSubrange(i..<min(b.count, i + Int.random(in: 1...64, using: &rng)))
            case 6: // duplicate a slice somewhere else
                let slice = Array(b[i..<min(b.count, i + Int.random(in: 1...256, using: &rng))])
                b.insert(contentsOf: slice, at: Int.random(in: 0...b.count, using: &rng))
            case 7, 8: // a whole number in the text becomes an extreme one
                func digit(_ c: UInt8) -> Bool { (c >= 48 && c <= 57) || c == 46 || c == 45 }
                guard let s = b[i...].firstIndex(where: digit) else { break }
                let e = b[s...].firstIndex { !digit($0) } ?? b.count
                b.replaceSubrange(s..<e, with: numbers.randomElement(using: &rng)!)
            default: // the first bytes hold most headers
                let h = Int.random(in: 0..<min(b.count, 128), using: &rng)
                b[h] = UInt8.random(in: 0...255, using: &rng)
            }
        }
        return Data(b)
    }

    func testMutatedFixturesNeverCrashOrHang() throws {
        let env = ProcessInfo.processInfo.environment
        let iterations = max(200, Int(env["DIKIZ_FUZZ_ITER"] ?? "") ?? 200)
        let seed = UInt64(env["DIKIZ_FUZZ_SEED"] ?? "") ?? 0xD1_12
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("print3d-fuzz-last")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var slowest = (0.0, "")
        for (f, (name, data)) in FixtureFactory.all().enumerated() {
            var rng = RNG(s: seed &+ UInt64(f) &* 1_000_003)
            let url = dir.appendingPathComponent(name)
            let kind = try XCTUnwrap(Print3DKind.detect(url: url))
            for i in 0..<iterations {
                try autoreleasepool {
                    try Self.mutate(data, &rng).write(to: url)
                    let start = DispatchTime.now().uptimeNanoseconds
                    let content = try? Print3DPreview.load(kind: kind, url: url, deadline: Deadline(seconds: 0.5))
                    if case .vector(let d)? = content { Self.draw { ctx in d.draw(in: ctx, rect: CGRect(x: 0, y: 0, width: 64, height: 64), foreground: .black, lightBackground: true, lineWidth: 1); return true } }
                    let t = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
                    if t > slowest.0 { slowest = (t, "\(name) #\(i)") }
                    if t > 0.3, let keep = env["DIKIZ_FUZZ_KEEP"] { // slow inputs for a closer look
                        try? FileManager.default.copyItem(at: url, to: URL(fileURLWithPath: keep).appendingPathComponent("\(i)-\(name)"))
                    }
                    XCTAssertLessThan(t, 1, "\(name) mutation \(i) took \(t) s")
                    if i % 10 == 0 { // the whole thumbnail path, with rendering
                        let t0 = DispatchTime.now().uptimeNanoseconds
                        let input = ThumbnailInput(url: url, maximumSize: CGSize(width: 64, height: 64), scale: 1, contentType: nil)
                        if let d = try? Print3DThumbnails.drawing(for: input) { Self.draw(d.draw) }
                        let tt = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
                        if tt > slowest.0 { slowest = (tt, "\(name) #\(i) thumbnail") }
                        XCTAssertLessThan(tt, Limits.thumbnailBudget, "\(name) mutation \(i) thumbnail took \(tt) s")
                    }
                }
            }
            try? FileManager.default.removeItem(at: url)
        }
        print("print3d fuzz: \(FixtureFactory.all().count) fixtures x \(iterations), slowest \(String(format: "%.3f", slowest.0)) s (\(slowest.1))")
    }

    static func draw(_ body: (CGContext) -> Bool) {
        let ctx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        _ = body(ctx)
    }
}
