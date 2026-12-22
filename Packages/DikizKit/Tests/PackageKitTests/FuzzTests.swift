import ContainerCore
import XCTest
@testable import PackageKit

/// Deterministic mutation fuzzing: no input may crash, hang or take longer than a second.
final class FuzzTests: PackageTestCase {
    struct RNG: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {            // SplitMix64
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    static func mutate(_ input: Data, _ rng: inout RNG) -> Data {
        var d = [UInt8](input)
        guard !d.isEmpty else { return input }
        switch Int.random(in: 0..<6, using: &rng) {
        case 0: return Data(d.prefix(Int.random(in: 0..<d.count, using: &rng)))                       // truncate
        case 1:                                                                                      // flip bits
            for _ in 0..<Int.random(in: 1...16, using: &rng) { d[Int.random(in: 0..<d.count, using: &rng)] ^= UInt8(1 << Int.random(in: 0..<8, using: &rng)) }
        case 2:                                                                                      // huge length fields
            let o = Int.random(in: 0..<d.count, using: &rng)
            for i in o..<min(d.count, o + [2, 4, 8].randomElement(using: &rng)!) { d[i] = 0xFF }
        case 3:                                                                                      // zero run
            let o = Int.random(in: 0..<d.count, using: &rng)
            for i in o..<min(d.count, o + 64) { d[i] = 0 }
        case 4:                                                                                      // header bytes
            for _ in 0..<4 { d[Int.random(in: 0..<min(d.count, 512), using: &rng)] = UInt8.random(in: 0...255, using: &rng) }
        default:                                                                                     // duplicate a slice
            let a = Int.random(in: 0..<d.count, using: &rng), n = min(d.count - a, Int.random(in: 1...256, using: &rng))
            d.insert(contentsOf: d[a..<(a + n)], at: Int.random(in: 0...d.count, using: &rng))
        }
        return Data(d)
    }

    /// DIKIZ_FUZZ=20 multiplies the iteration counts (deep local runs); DIKIZ_FUZZ_SEED varies them.
    static let factor = ProcessInfo.processInfo.environment["DIKIZ_FUZZ"].flatMap(Int.init) ?? 1
    static let seed = ProcessInfo.processInfo.environment["DIKIZ_FUZZ_SEED"].flatMap(UInt64.init) ?? 0

    private func timed(_ label: String, _ worst: inout Double, _ body: () throws -> Void) {
        let t = Date()
        _ = try? body()
        let dt = Date().timeIntervalSince(t)
        worst = max(worst, dt)
        XCTAssertLessThan(dt, 1.0, "\(label) took \(dt) s")
    }

    func testMutatedFiles() throws {
        let box = try Sandbox()
        for (n, sample) in Samples.files.enumerated() {
            let original = try Data(contentsOf: fixture(sample.path))
            var rng = RNG(state: Self.seed &+ UInt64(n + 1) &* 7919)
            var worst = 0.0
            let name = fixture(sample.path).lastPathComponent
            for i in 0..<(200 * Self.factor) {
                let url = try box.file("f\(n)/\(name)", Self.mutate(original, &rng))
                timed("\(sample.path) #\(i)", &worst) { _ = try PackageInspector.inspect(url: url).report.plainText }
                if i % 10 == 0 {
                    timed("thumb \(sample.path) #\(i)", &worst) {
                        _ = try PackageThumbnails.drawing(for: .init(url: url, maximumSize: CGSize(width: 64, height: 64), scale: 1, contentType: nil))
                    }
                }
            }
            print(String(format: "fuzz %@: worst %.0f ms", sample.path, worst * 1000))
        }
    }

    /// Containers hide mutations behind CRC checks, so the inner formats are fuzzed directly.
    func testMutatedInnerFormats() throws {
        func member(_ rel: String, _ name: String) throws -> Data {
            let z = try ZipArchive(url: fixture(rel)); return try z.data(for: XCTUnwrap(z.entry(named: name)))
        }
        let xar = try XarArchive(url: fixture("pkg/component.pkg"))
        func xarMember(_ name: String) throws -> Data { try xar.data(XCTUnwrap(xar.entries.first { $0.path == name }), maxBytes: 1 << 20) }
        let cases: [(String, Data, (Data) throws -> Void)] = [
            ("axml", try member("apk/demo.apk", "AndroidManifest.xml"), { _ = AndroidInspector.read(manifest: try AXML.parse($0)) }),
            ("arsc", try member("apk/demo.apk", "resources.arsc"), { let t = try ResourceTable.parse($0); _ = t.string(0x7F01_0000); _ = t.files(0x7F02_0000) }),
            ("proto-xml", try member("apk/demo.aab", "base/manifest/AndroidManifest.xml"), { _ = AndroidInspector.read(manifest: try ProtoXML.parse($0)) }),
            ("proto-res", try member("apk/demo.aab", "base/resources.pb"), { _ = try ProtoXML.resourceTable($0) }),
            ("bom", try xarMember("Bom"), { _ = try BOMStore.parse($0).lines }),
            ("cpio", try Decompress.auto(try xarMember("Scripts"), maxOutput: 1 << 20), { _ = try CpioArchive($0).entries }),
            ("cgbi", try member("ipa/Demo.ipa", "Payload/Demo.app/AppIcon60x60@3x.png"), { _ = Images.decode($0) }),
            ("profile", try member("ipa/Demo.ipa", "Payload/Demo.app/embedded.mobileprovision"), { _ = AppleInspector.profileSection($0) }),
            ("pass.json", try member("pkpass/demo.pkpass", "pass.json"), { _ = try JSONSerialization.jsonObject(with: $0) }),
        ]
        for (n, c) in cases.enumerated() {
            var rng = RNG(state: Self.seed &+ UInt64(n + 100) &* 104_729)
            var worst = 0.0
            for i in 0..<(400 * Self.factor) { let m = Self.mutate(c.1, &rng); timed("\(c.0) #\(i)", &worst) { try c.2(m) } }
            print(String(format: "fuzz inner %@: worst %.0f ms", c.0, worst * 1000))
        }
    }

    func testMutatedBundles() throws {
        let box = try Sandbox()
        // The first preview of a bundle also loads what macOS needs for it, 0.1 s here and over 1 s on GitHub's machine;
        // the limit is about damaged files.
        _ = try PackageInspector.inspect(url: fixture("bundles/Demo_app")).report.plainText
        let targets: [(String, String)] = [
            ("bundles/Demo_app", "Contents/Info.plist"), ("bundles/Demo_app", "Contents/MacOS/Demo"), ("bundles/Demo_app", "Contents/Resources/AppIcon.icns"),
            ("xcarchive/Demo_xcarchive", "Info.plist"), ("xcodeproj/Demo_xcodeproj", "project.pbxproj"),
            ("xcodeproj/Demo_xcworkspace", "contents.xcworkspacedata"), ("vm/Demo_utm", "config.plist"), ("vm/Demo_utm", "screenshot.png"),
            ("vm/Demo_vmwarevm", "Demo.vmx"), ("vm/Demo_pvm", "config.pvs"), ("dmg/Demo_sparsebundle", "Info.plist"),
        ]
        for (n, (bundle, file)) in targets.enumerated() {
            let url = try box.bundle(bundle)
            let target = url.appendingPathComponent(file)
            let original = try Data(contentsOf: target)
            var rng = RNG(state: Self.seed &+ UInt64(n + 500) &* 15_485_863)
            var worst = 0.0
            for i in 0..<(200 * Self.factor) {
                try Self.mutate(original, &rng).write(to: target)
                timed("\(bundle)/\(file) #\(i)", &worst) { _ = try PackageInspector.inspect(url: url).report.plainText }
            }
            try original.write(to: target)
            print(String(format: "fuzz %@/%@: worst %.0f ms", bundle, file, worst * 1000))
        }
    }
}
