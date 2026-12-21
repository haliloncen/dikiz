import Core
import XCTest
@testable import DikizHost

final class PluginKitParserTests: XCTestCase {
    func testParsesListingLines() throws {
        let text = try String(contentsOf: fixture("pluginkit-mAv.txt"), encoding: .utf8)
        let lines = PluginKitParser.parse(text)
        XCTAssertEqual(lines.map(\.bundleID), [
            "com.apple.QuickLookUIFramework.QLPreviewGenerationExtension", "com.example.viewer.preview",
            "com.example.other.preview", "works.halil.dikiz.code.preview", "works.halil.dikiz.code.preview",
            "com.apple.HydraQLThumbnailExtension", "com.example.old.preview", "com.example.notql",
        ])
        XCTAssertEqual(lines[6].election, .superseded)
        XCTAssertEqual(lines[0].election, .automatic)
        XCTAssertEqual(lines[1].election, .enabled)
        XCTAssertEqual(lines[2].election, .disabled)
        XCTAssertEqual(lines[1].version, "2.1")
        XCTAssertEqual(lines[1].path, "/Applications/Example Viewer.app/Contents/PlugIns/Example Preview.appex")
    }

    func testMalformedListingsAreSkipped() {
        XCTAssertTrue(PluginKitParser.parse("").isEmpty)
        XCTAssertTrue(PluginKitParser.parse(" (0 plug-ins)\n").isEmpty)
        XCTAssertTrue(PluginKitParser.parse("+\t\t\t\n-()\t/x\n(((\t)))\n").isEmpty)
        XCTAssertTrue(PluginKitParser.parse("a(1)\tb\tc\tnot/absolute\n").isEmpty)
        XCTAssertEqual(PluginKitParser.parse("a.b(1)\t/abs.appex\r\n").first?.path, "/abs.appex")
        for flags in ["=", "+=", "=+", "-="] {
            XCTAssertEqual(PluginKitParser.parse("\(flags)  a.b(1)\t/abs.appex").first?.election, .superseded, flags)
        }
    }

    func testPlistFacts() throws {
        let qlgen = try XCTUnwrap(PluginKitParser.facts(fromPlistData: Data(contentsOf: fixture("plists/apple-qlgen.plist"))))
        XCTAssertEqual(qlgen.point, .preview)
        XCTAssertEqual(qlgen.supportedTypes, ["public.plain-text", "public.json", "net.daringfireball.markdown"])
        XCTAssertFalse(qlgen.isExtensionKit)

        let ekit = try XCTUnwrap(PluginKitParser.facts(fromPlistData: Data(contentsOf: fixture("plists/ekit-text-thumb.plist"))))
        XCTAssertEqual(ekit.point, .thumbnail)
        XCTAssertTrue(ekit.isExtensionKit)
        XCTAssertEqual(ekit.bundleID, "com.apple.quicklook.thumbnail.TextExtension")

        let binary = try XCTUnwrap(PluginKitParser.facts(fromPlistData: Data(contentsOf: fixture("plists/dikiz-code-binary.plist"))))
        XCTAssertEqual(binary.supportedTypes, ["public.swift-source", "public.yaml"])

        XCTAssertNil(PluginKitParser.facts(fromPlistData: try Data(contentsOf: fixture("plists/share-ext.plist"))), "not Quick Look")
        XCTAssertNil(PluginKitParser.facts(fromPlistData: try Data(contentsOf: fixture("plists/garbage.plist"))))
        XCTAssertNil(PluginKitParser.facts(fromPlistData: Data()))
        XCTAssertNil(PluginKitParser.facts(fromPlistData: Data(repeating: 0, count: 5 * 1024 * 1024)), "size cap")
    }

    /// The parser rejects a plist that defines its own entities. The control shows that the entity
    /// is the reason: the same file with a plain name is read.
    func testExternalEntitiesAreNotResolved() throws {
        let text = try String(contentsOf: fixture("plists/entity.plist"), encoding: .utf8)
        XCTAssertTrue(text.contains("<!ENTITY xxe SYSTEM \"file:///etc/hosts\">"), "fixture")
        XCTAssertNil(PluginKitParser.facts(fromPlistData: Data(text.utf8)))
        let plain = text.split(separator: "\n").filter { !$0.hasPrefix("<!DOCTYPE") }.joined(separator: "\n")
            .replacingOccurrences(of: "&xxe;", with: "Plain Name")
        XCTAssertEqual(PluginKitParser.facts(fromPlistData: Data(plain.utf8))?.displayName, "Plain Name")
    }

    func testFuzzListingAndPlists() throws {
        let inputs = try ["pluginkit-mAv.txt", "plists/apple-qlgen.plist", "plists/ekit-text-thumb.plist",
                          "plists/dikiz-code-binary.plist", "plists/hydra-thumb.plist"].map { try Data(contentsOf: fixture($0)) }
        var rng = SeededRNG(seed: 0xD1C12)
        var worst = 0.0
        for (i, seed) in inputs.enumerated() {
            for _ in 0..<250 {
                let m = mutate(seed, rng: &rng)
                let t = Date()
                if i == 0 { _ = PluginKitParser.parse(String(decoding: m, as: UTF8.self)) }
                _ = PluginKitParser.facts(fromPlistData: m)
                let dt = Date().timeIntervalSince(t)
                worst = max(worst, dt)
                XCTAssertLessThan(dt, 1.0)
            }
        }
        print("fuzz worst case: \(Int(worst * 1000)) ms")
    }
}

final class InventoryTests: XCTestCase {
    static let plistByPath: [String: String] = [
        "/System/Library/Frameworks/QuickLookUI.framework/Versions/A/PlugIns/QLPreviewGenerationExtension.appex": "apple-qlgen",
        "/Applications/Example Viewer.app/Contents/PlugIns/Example Preview.appex": "example-preview",
        "/Applications/Other.app/Contents/PlugIns/OtherPreview.appex": "other-preview",
        "/Applications/Old Viewer.app/Contents/PlugIns/OldPreview.appex": "other-preview",
        "/Applications/Dikiz.app/Contents/PlugIns/CodePreview.appex": "dikiz-code",
        "/Users/dev/build/Dikiz.app/Contents/PlugIns/CodePreview.appex": "dikiz-code-binary",
        "/System/Library/PrivateFrameworks/Hydra.framework/Plugins/HydraQLThumbnailExtension.appex": "hydra-thumb",
        "/Applications/Other.app/Contents/PlugIns/Share.appex": "share-ext",
        "/System/Library/ExtensionKit/Extensions/TextThumbnailExtension.appex": "ekit-text-thumb",
        "/System/Library/ExtensionKit/Extensions/Broken.appex": "garbage",
    ]

    static func sample() throws -> ExtensionInventory {
        let text = try String(contentsOf: fixture("pluginkit-mAv.txt"), encoding: .utf8)
        return ExtensionInventory.build(pluginKitOutput: text,
                                        extensionKitAppexes: ["/System/Library/ExtensionKit/Extensions/TextThumbnailExtension.appex",
                                                              "/System/Library/ExtensionKit/Extensions/Broken.appex"]) { path in
            plistByPath[path].flatMap { try? Data(contentsOf: fixture("plists/\($0).plist")) }
        }
    }

    func testBuildsInventory() throws {
        let inv = try Self.sample()
        XCTAssertEqual(inv.extensions.count, 8, inv.extensions.map(\.bundleID).description)
        let viewer = try XCTUnwrap(inv.extensions.first { $0.bundleID == "com.example.viewer.preview" })
        XCTAssertEqual(viewer.owner, .thirdParty)
        XCTAssertEqual(viewer.displayName, "Example Viewer")
        XCTAssertEqual(viewer.parentApp, "Example Viewer.app")
        XCTAssertTrue(viewer.isActive)
        XCTAssertFalse(try XCTUnwrap(inv.extensions.first { $0.bundleID == "com.example.other.preview" }).isActive)
        let old = try XCTUnwrap(inv.extensions.first { $0.bundleID == "com.example.old.preview" })
        XCTAssertFalse(old.isActive)
        XCTAssertEqual(DiagnosticsReport.stateText(old), L10n.text(.stateSuperseded))
        let ekit = try XCTUnwrap(inv.extensions.first { $0.isExtensionKit })
        XCTAssertEqual(ekit.owner, .apple)
        XCTAssertEqual(ekit.point, .thumbnail)
        XCTAssertEqual(inv.extensions.filter { $0.owner == .dikiz }.count, 2)
        XCTAssertEqual(inv.duplicateDikizRegistrations.keys.sorted(), ["works.halil.dikiz.code.preview"])
        XCTAssertFalse(inv.extensions.contains { $0.bundleID == "com.example.notql" })
    }

    func testVirtualDikizFillsOnlyUnregisteredAppexes() throws {
        let inv = try Self.sample()
        let virtuals = ExtensionInventory.virtualDikiz(pluginsDirectory: nil)
        XCTAssertEqual(virtuals.count, Appex.allCases.count)
        XCTAssertTrue(virtuals.allSatisfy { $0.owner == .dikiz && $0.isVirtual })
        let code = try XCTUnwrap(virtuals.first { $0.bundleID == Appex.codePreview.bundleIdentifier })
        XCTAssertTrue(code.supportedTypes.contains("public.swift-source"))
        let merged = inv.with(virtualDikiz: virtuals)
        XCTAssertEqual(merged.extensions.filter { $0.bundleID == Appex.codePreview.bundleIdentifier }.count, 2, "registered copies kept, no virtual added")
        XCTAssertEqual(merged.extensions.filter(\.isVirtual).count, Appex.allCases.count - 1)
    }

    func testVirtualDikizPrefersEmbeddedPlists() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plugins-\(UUID().uuidString)")
        let contents = dir.appendingPathComponent("CodePreview.appex/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.copyItem(at: fixture("plists/dikiz-code.plist"), to: contents.appendingPathComponent("Info.plist"))
        let virtuals = ExtensionInventory.virtualDikiz(pluginsDirectory: dir)
        XCTAssertEqual(virtuals.first { $0.bundleID == Appex.codePreview.bundleIdentifier }?.supportedTypes, ["public.swift-source", "public.yaml"])
    }

    func testOwnerClassification() {
        XCTAssertEqual(InstalledExtension.owner(bundleID: "works.halil.dikiz.plain.preview", path: "/x"), .dikiz)
        XCTAssertEqual(InstalledExtension.owner(bundleID: "works.halil.dikizery", path: "/x"), .thirdParty)
        XCTAssertEqual(InstalledExtension.owner(bundleID: "com.apple.foo", path: "/Applications/x"), .apple)
        XCTAssertEqual(InstalledExtension.owner(bundleID: "org.x", path: "/System/Library/x.appex"), .apple)
    }

    /// Read-only scan of this Mac: `pluginkit -mAv` and the ExtensionKit folder (no registration).
    ///
    /// This Mac: it runs pluginkit and times it (5 s) by design. CI skips it (`SWIFT_TEST_SKIP` matches `ThisMac`,
    /// .github/workflows/ci.yml): a hosted runner's extensions and CPUs are not the ones this is about.
    func testLiveScanOfThisMac() throws {
        let t = Date()
        let inv = ExtensionInventory.scanSystem()
        let ms = Int(Date().timeIntervalSince(t) * 1000)
        print("live scan: \(inv.extensions.count) Quick Look extensions in \(ms) ms; errors: \(inv.errors)")
        XCTAssertTrue(inv.errors.isEmpty, inv.errors.description)
        XCTAssertTrue(inv.extensions.contains { $0.bundleID == "com.apple.QuickLookUIFramework.QLPreviewGenerationExtension" })
        if FileManager.default.fileExists(atPath: "/System/Library/ExtensionKit/Extensions/TextThumbnailExtension.appex") {
            let text = try XCTUnwrap(inv.extensions.first { $0.isExtensionKit && $0.bundleID.hasSuffix("TextExtension") })
            XCTAssertTrue(text.supportedTypes.contains("public.plain-text"))
        }
        XCTAssertLessThan(ms, 5_000, "scan budget")
    }
}
