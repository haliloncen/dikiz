import ContainerCore
import XCTest
@testable import PackageKit

/// Targeted checks of the binary parsers and the privacy rules (goldens cover the full reports).
final class ParserTests: PackageTestCase {
    private func data(_ rel: String) throws -> Data { try Data(contentsOf: fixture(rel)) }

    private func zipMember(_ rel: String, _ name: String) throws -> Data {
        let zip = try ZipArchive(url: fixture(rel))
        return try zip.data(for: XCTUnwrap(zip.entry(named: name)))
    }

    func testAndroidBinaryXMLAndResources() throws {
        let root = try AXML.parse(zipMember("apk/demo.apk", "AndroidManifest.xml"))
        XCTAssertEqual(root.name, "manifest")
        XCTAssertEqual(root.attr("package")?.text, "works.halil.dikiz.demo")
        let app = AndroidInspector.read(manifest: root)
        guard case .reference(let labelID, _)? = app.labelRef, case .reference(let iconID, _)? = app.iconRef else { return XCTFail("label/icon should be references") }
        let table = try ResourceTable.parse(zipMember("apk/demo.apk", "resources.arsc"))
        XCTAssertEqual(table.string(labelID), "Dikiz Demo", "default configuration wins over the Turkish one")
        let files = table.files(iconID)
        XCTAssertTrue(files.contains { $0.hasSuffix(".png") && $0.contains("xxhdpi") }, "\(files)")
        XCTAssertGreaterThan(files.count, 1)
    }

    func testAndroidProtoManifestMatchesBinaryManifest() throws {
        let binary = AndroidInspector.read(manifest: try AXML.parse(zipMember("apk/demo.apk", "AndroidManifest.xml")))
        let proto = AndroidInspector.read(manifest: try ProtoXML.parse(zipMember("apk/demo.aab", "base/manifest/AndroidManifest.xml")))
        XCTAssertEqual(binary.package, proto.package)
        XCTAssertEqual(binary.versionCode, proto.versionCode)
        XCTAssertEqual(binary.permissions, proto.permissions)
        XCTAssertEqual(binary.launcher, proto.launcher)
        XCTAssertEqual(binary.minSDK, proto.minSDK)
    }

    func testApkSigningBlock() throws {
        let block = try AndroidInspector.apkSigningBlock(url: fixture("apk/demo.apk"))
        XCTAssertTrue(block.schemes.contains("v2"))
        XCTAssertEqual(Certs.summary(der: try XCTUnwrap(block.certificate))?.commonName, "Dikiz Fixture")
    }

    func testMachO() throws {
        let m = try MachOFile.read(fixture("bin/libdikiz.dylib"))
        XCTAssertTrue(m.isUniversal)
        XCTAssertEqual(m.slices.map(\.cpu), ["x86_64", "arm64"])
        XCTAssertTrue(m.primary.libraries.contains { $0.contains("libSystem") })
        XCTAssertNotNil(m.primary.uuid)
        XCTAssertTrue(try XCTUnwrap(m.primary.codeSignature).isAdHoc)
    }

    func testJavaClassAndFatBinaryShareAMagicNumber() throws {
        XCTAssertTrue(JavaClass.sniff(try data("java/Main.class")))
        XCTAssertFalse(MachOFile.sniff(try data("java/Main.class")))
        XCTAssertTrue(MachOFile.sniff(try data("bin/libdikiz.dylib")))
        XCTAssertFalse(JavaClass.sniff(try data("bin/libdikiz.dylib")))
    }

    func testXarAndBom() throws {
        let xar = try XarArchive(url: fixture("pkg/product.pkg"))
        XCTAssertTrue(xar.entries.contains { $0.path == "Distribution" })
        let bomEntry = try XCTUnwrap(xar.entries.first { $0.path.hasSuffix("/Bom") })
        let bom = try BOMStore.parse(try xar.data(bomEntry, maxBytes: 1 << 20))
        XCTAssertTrue(bom.lines.contains { $0.hasSuffix("share/doc/README.txt  8 B") }, "\(bom.lines)")
    }

    func testCpioNewcAndOdc() throws {
        func newc(_ name: String, _ body: String) -> Data {
            let n = name.utf8.count + 1
            func h(_ v: Int) -> String { String(format: "%08X", v) }
            var d = Data(("070701" + h(1) + h(0o100644) + h(0) + h(0) + h(1) + h(0) + h(body.utf8.count) + h(0) + h(0) + h(0) + h(0) + h(n) + h(0)).utf8)
            d.append(Data(name.utf8)); d.append(0)
            while d.count % 4 != 0 { d.append(0) }
            d.append(Data(body.utf8))
            while d.count % 4 != 0 { d.append(0) }
            return d
        }
        func odc(_ name: String, _ body: String) -> Data {
            func o(_ v: Int, _ w: Int) -> String { let s = String(v, radix: 8); return String(repeating: "0", count: w - s.count) + s }
            let head = "070707" + o(1, 6) + o(1, 6) + o(0o100644, 6) + o(0, 6) + o(0, 6) + o(1, 6) + o(0, 6) + o(0, 11) + o(name.utf8.count + 1, 6) + o(body.utf8.count, 11)
            return Data(head.utf8) + Data(name.utf8) + Data([0]) + Data(body.utf8)
        }
        for make in [newc, odc] {
            let a = try CpioArchive(make("./a.txt", "hello") + make("TRAILER!!!", ""))
            XCTAssertEqual(a.entries.map(\.name), ["./a.txt"])
            XCTAssertEqual(a.entries.first?.size, 5)
        }
    }

    func testWasm() throws {
        let m = try WasmModule.parse(try data("wasm/demo.wasm"))
        XCTAssertEqual(m.definedFunctions, 2)
        XCTAssertEqual(m.imports.count, 3)
        XCTAssertEqual(m.exports.count, 3)
        XCTAssertEqual(m.customSections, ["producers", "name", "target_features"].filter { m.customSections.contains($0) })
    }

    func testCgBIPNGIsDecoded() throws {
        let icon = try zipMember("ipa/Demo.ipa", "Payload/Demo.app/AppIcon60x60@3x.png")
        XCTAssertTrue(Images.isCgBI(icon))
        let image = try XCTUnwrap(Images.decodeCgBI(icon))
        XCTAssertEqual(image.width, 180)
        // Centre is light blue, so channel order must not be swapped.
        let rep = NSBitmapImageRep(cgImage: image)
        let c = try XCTUnwrap(rep.colorAt(x: 90, y: 90)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(c.blueComponent, c.redComponent)
    }

    func testCertificateChainStartsAtTheSigner() {
        let root = Certs.Summary(commonName: "Root", issuer: "Root"), mid = Certs.Summary(commonName: "CA", issuer: "Root"), leaf = Certs.Summary(commonName: "Leaf", issuer: "CA")
        XCTAssertEqual(CMSInfo.chain([mid, root, leaf], leaf: leaf).map(\.commonName), ["Leaf", "CA", "Root"])
        let looped = Certs.Summary(commonName: "X", issuer: "Y"), back = Certs.Summary(commonName: "Y", issuer: "X")
        XCTAssertEqual(CMSInfo.chain([looped, back], leaf: looped).count, 2)
    }

    func testXMLRejectsEntityDeclarations() {
        let bomb = "<?xml version=\"1.0\"?><!DOCTYPE l [<!ENTITY a \"aaaa\"><!ENTITY b \"&a;&a;&a;\">]><l>&b;</l>"
        XCTAssertThrowsError(try XMLNode.parse(Data(bomb.utf8)))
        let external = "<?xml version=\"1.0\"?><!DOCTYPE l [<!ENTITY x SYSTEM \"file:///etc/hosts\">]><l>&x;</l>"
        XCTAssertThrowsError(try XMLNode.parse(Data(external.utf8)))
        XCTAssertThrowsError(try Plist.parse(Data(external.utf8)))
    }

    func testDecompressionIsBounded() throws {
        // 4 MB of zeros deflates to ~4 KB; output is cut off exactly at the cap.
        let zeros = Data(count: 4 << 20)
        let deflated = try (zeros as NSData).compressed(using: .zlib) as Data
        XCTAssertEqual(try Decompress.rawDeflate(deflated, maxOutput: 1 << 20).count, 1 << 20)
        XCTAssertEqual(try Decompress.rawDeflate(deflated, maxOutput: 5 << 20).count, zeros.count)
    }

    func testControlAndBidiCharactersAreNeutralised() {
        let s = Fmt.clean("evil\u{202E}gpj.exe\u{0007}\nnext")
        XCTAssertFalse(s.unicodeScalars.contains { $0.value == 0x202E || $0.value == 7 })
    }

    /// A script that carries a (fake) private key must not be shown.
    func testSecretsInJarManifestAndWatAreHidden() throws {
        let box = try Sandbox()
        let begin = "-----BEGIN RSA " + "PRIVATE KEY-----"
        let wat = try box.file("leak.wat", Data((begin + "\nMIIBOgIBAAJBAKj34GkxFhD90vcNLYLInFEX6Ppy1tPf9Cnzj4p4WGeKLs1Pt8Qu\n-----END RSA PRIVATE KEY-----\n").utf8))
        let report = try PackageInspector.inspect(url: wat).report
        XCTAssertFalse(report.plainText.contains("MIIBOgIBAAJBAKj34"))
        XCTAssertEqual(report.warnings, ["Content hidden: looks like a secret key."])
    }

    func testUnknownAndEmptyInputsGiveAFallbackCard() async throws {
        let box = try Sandbox()
        for (name, body) in [("empty.dmg", Data()), ("text.pkg", Data("hello".utf8)), ("zeros.apk", Data(count: 2048)), ("a.ipa", Data("PK\u{3}\u{4}".utf8))] {
            let url = try box.file(name, body)
            let i: Inspection
            do { i = try PackageInspector.inspect(url: url) } catch { i = PackageInspector.fallback(url: url, error: error) }
            XCTAssertEqual(i.report.title, name)
            XCTAssertFalse(i.report.sections.isEmpty, name)
        }
        let missing = PackageInspector.fallback(url: box.root.appendingPathComponent("gone.pkg"), error: ParseError.truncated)
        XCTAssertFalse(missing.report.sections.isEmpty)
    }

    func testBundlesWithMissingPiecesDoNotThrowUnexpectedly() throws {
        let box = try Sandbox()
        for ext in ["app", "framework", "bundle", "kext", "appex", "plugin"] {
            let dir = box.root.appendingPathComponent("Empty.\(ext)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let r = try PackageInspector.inspect(url: dir).report
            XCTAssertEqual(r.title, "Empty")
            XCTAssertFalse(r.warnings.isEmpty)
        }
        for ext in ["xcarchive", "utm", "vmwarevm", "pvm", "xcodeproj", "xcworkspace", "pkpass", "sparsebundle"] {
            let dir = box.root.appendingPathComponent("Empty.\(ext)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            XCTAssertThrowsError(try PackageInspector.inspect(url: dir), ext)
        }
    }

    /// An archive must not make us read outside its own bundle.
    func testXcarchiveApplicationPathTraversalIsIgnored() throws {
        let box = try Sandbox()
        let dir = box.root.appendingPathComponent("Evil.xcarchive")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let plist: [String: Any] = ["Name": "Evil", "ApplicationProperties": ["ApplicationPath": "../../../../../../../../System/Applications/Calculator.app"]]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: dir.appendingPathComponent("Info.plist"))
        let i = try PackageInspector.inspect(url: dir)
        XCTAssertNil(i.icon)
        XCTAssertFalse(i.report.plainText.contains("Calculator"))
    }

    /// Extreme header values that once trapped (found by fuzzing and the follow-up audit).
    func testExtremeHeaderValuesDoNotTrap() throws {
        let box = try Sandbox()
        func patch(_ rel: String, _ name: String, _ edits: [(Int, [UInt8])]) throws -> URL {
            var d = [UInt8](try data(rel))
            for (o, bytes) in edits { let at = o >= 0 ? o : d.count + o; for (i, b) in bytes.enumerated() { d[at + i] = b } }
            return try box.file(name, Data(d))
        }
        let ff8 = [UInt8](repeating: 0xFF, count: 8)
        let cases = [
            try patch("iso/gpt.img", "lba.img", [(512 + 72, ff8)]),
            try patch("iso/gpt.img", "range.img", [(2 * 512 + 32, ff8), (2 * 512 + 40, ff8)]),
            try patch("dmg/udzo.dmg", "sectors.dmg", [(-512 + 0x1EC, ff8)]),
            try patch("dmg/udzo.dmg", "xml.dmg", [(-512 + 0xD8, ff8), (-512 + 0xE0, ff8)]),
            try patch("iso/joliet.iso", "block.iso", [(0x8000 + 128, [0, 0, 0, 0])]),
            try patch("bin/libdikiz.so", "shoff.so", [(40, [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x7F])]),
            try patch("bin/libdikiz.so", "phoff.so", [(32, ff8)]),
            try box.file("fat64.dylib", Data([0xCA, 0xFE, 0xBA, 0xBF, 0, 0, 0, 1] + [UInt8](repeating: 0xFF, count: 64))),
            try box.file("names.a", Data(("!<arch>\n" + "//              " + String(repeating: " ", count: 32) + "4         `\nab/\n"
                                          + "/-3             " + String(repeating: " ", count: 32) + "0         `\n").utf8)),
            try box.file("name.wasm", Data([0, 0x61, 0x73, 0x6D, 1, 0, 0, 0, 0, 10] + [UInt8](repeating: 0xFF, count: 9) + [0x01])),
            try box.file("huge.ovf", Data("""
            <Envelope><DiskSection><Disk diskId="d" capacity="18446744073709551615" capacityAllocationUnits="byte * 2^59"/></DiskSection>\
            <VirtualSystem><Item><ResourceType>4</ResourceType><VirtualQuantity>18446744073709551615</VirtualQuantity></Item></VirtualSystem></Envelope>
            """.utf8)),
        ]
        for url in cases {
            let result = Result { try PackageInspector.inspect(url: url).report.plainText }
            if case .failure(let e) = result { XCTAssertTrue(e is ParseError, "\(url.lastPathComponent): \(e)") }
        }
        // The same fat64 header read from memory (binary inside an IPA).
        XCTAssertThrowsError(try MachOFile.read(data: Data([0xCA, 0xFE, 0xBA, 0xBF, 0, 0, 0, 1] + [UInt8](repeating: 0xFF, count: 64))))
    }

    func testResourceReferenceCyclesEnd() throws {
        // 500 configurations in which 7f010001 refers to 7f010002 and back.
        let chunk = AndroidBytes.type(1, values: [nil, (1, 0x7F01_0002), (1, 0x7F01_0001)])
        let t = try ResourceTable.parse(AndroidBytes.table(strings: [], types: Array(repeating: chunk, count: 500)))
        XCTAssertNil(t.string(0x7F01_0001))
        XCTAssertEqual(t.files(0x7F01_0001), [])
    }

    func testBinarySniffingForOtherLanes() throws {
        XCTAssertTrue(PackageInspector.canInspectBinary(fixture("bundles/Demo_app/Contents/MacOS/Demo")))
        XCTAssertTrue(PackageInspector.canInspectBinary(fixture("bin/libdikiz.so")))
        XCTAssertFalse(PackageInspector.canInspectBinary(fixture("wasm/demo.wat")))
    }
}
