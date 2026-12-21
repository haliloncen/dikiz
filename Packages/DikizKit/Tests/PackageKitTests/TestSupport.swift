import Core
import Foundation
import RenderKit
import XCTest
@testable import PackageKit

/// URL of a file in this test target's Fixtures folder (bundled copy, read-only).
func fixture(_ name: String) -> URL {
    Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent(name)
}

/// Golden files live in the source tree (DIKIZ_UPDATE_GOLDEN=1 rewrites them).
func golden(_ name: String, file: StaticString = #filePath) -> URL {
    URL(fileURLWithPath: "\(file)").deletingLastPathComponent().appendingPathComponent("Fixtures/golden/\(name)")
}

/// Bundle fixtures are committed without their real extension (so Finder and LaunchServices never
/// see an .app in the repository); tests copy them to a temp folder under the real name.
final class Sandbox {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-package-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// "bundles/Demo_app" -> <temp>/Demo.app
    func bundle(_ rel: String) throws -> URL {
        let src = fixture(rel)
        let name = src.lastPathComponent.replacingOccurrences(of: "_", with: ".")
        let dst = root.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: dst.path) { return dst }
        try FileManager.default.copyItem(at: src, to: dst)
        let inner = dst.appendingPathComponent("Products/Applications/Demo_app")
        if FileManager.default.fileExists(atPath: inner.path) {
            try FileManager.default.moveItem(at: inner, to: inner.deletingLastPathComponent().appendingPathComponent("Demo.app"))
        }
        return dst
    }

    func file(_ name: String, _ data: Data) throws -> URL {
        let u = root.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: u)
        return u
    }
}

/// Every fixture PackageKit ships, with the golden name.
enum Samples {
    static let files: [(path: String, golden: String)] = [
        ("pkg/component.pkg", "pkg-component"), ("pkg/product.pkg", "pkg-product"), ("pkg/signed.pkg", "pkg-signed"), ("pkg/bzip2.pkg", "pkg-bzip2"),
        ("dmg/udzo.dmg", "dmg-udzo"), ("dmg/encrypted.dmg", "dmg-encrypted"), ("dmg/disk.sparseimage", "dmg-sparseimage"),
        ("iso/joliet.iso", "iso-joliet"), ("iso/gpt.img", "img-gpt"), ("iso/mbr.img", "img-mbr"), ("iso/floppy.img", "img-floppy"),
        ("ipa/Demo.ipa", "ipa"), ("apk/demo.apk", "apk"), ("apk/demo.aab", "aab"), ("apk/demo.xapk", "xapk"),
        ("bundles/Demo_app/Contents/MacOS/Demo", "macho-universal"), ("bin/libdikiz.dylib", "macho-dylib"), ("bin/dikiz.o", "macho-object"), ("bin/libdikiz.a", "ar-archive"), ("bin/libdikiz-universal.a", "ar-universal"),
        ("bin/libdikiz.so", "elf"), ("bin/dikiz.exe", "pe-exe"), ("bin/dikiz.dll", "pe-dll"),
        ("wasm/demo.wasm", "wasm"), ("wasm/demo.wat", "wat"), ("wasm/component.wasm", "wasm-component"),
        ("vm/demo.ovf", "ovf"), ("vm/demo.ova", "ova"),
        ("pkpass/demo.pkpass", "pkpass"), ("pkpass/localised.pkpass", "pkpass-localised"), ("java/demo.jar", "jar"), ("java/Main.class", "class"),
    ]

    static let bundles: [(path: String, golden: String)] = [
        ("bundles/Demo_app", "bundle-app"), ("bundles/Demo_bundle", "bundle-bundle"), ("xcarchive/Demo_xcarchive", "xcarchive"), ("xcarchive/DemoIOS_xcarchive", "xcarchive-ios"),
        ("xcodeproj/Demo_xcodeproj", "xcodeproj"), ("xcodeproj/Demo_xcworkspace", "xcworkspace"),
        ("dmg/Demo_sparsebundle", "dmg-sparsebundle"), ("bin/Demo.dSYM", "dsym"),
        ("vm/Demo_utm", "utm"), ("vm/Demo_vmwarevm", "vmwarevm"), ("vm/Demo_pvm", "pvm"),
    ]
}

class PackageTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        Loc.forcedLanguage = "en"
    }

    override func tearDown() {
        Loc.forcedLanguage = nil
        super.tearDown()
    }
}

/// Small writers for files that carry synthetic secrets or damage; nothing like that is committed.
enum Make {
    /// Split so that this source file itself never looks like a key.
    static let fakeKey = "-----BEGIN RSA " + "PRIVATE KEY-----\n" + fakeKeyBody + "\n-----END RSA " + "PRIVATE KEY-----\n"
    static let fakeKeyBody = "MIIBOgIBAAJBAKj34GkxFhD90vcNLYLInFEX6Ppy1tPf9Cnzj4p4WGeKLs1Pt8Qu"

    static func le(_ v: Int, _ n: Int) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) }) }
    static func be(_ v: Int, _ n: Int) -> Data { Data(le(v, n).reversed()) }

    static func crc32(_ d: Data) -> Int {
        var c: UInt32 = 0xFFFF_FFFF
        for b in d { c ^= UInt32(b); for _ in 0..<8 { c = c & 1 == 1 ? (c >> 1) ^ 0xEDB8_8320 : c >> 1 } }
        return Int(~c)
    }

    private static func join(_ parts: [Data]) -> Data { parts.reduce(into: Data()) { $0.append($1) } }

    /// Stored (uncompressed) zip.
    static func zip(_ files: [(String, Data)]) -> Data {
        var out = Data(), directory = Data()
        for (name, body) in files {
            let n = Data(name.utf8), crc = le(crc32(body), 4), size = le(body.count, 4), nameLength = le(n.count, 2)
            directory.append(join([le(0x0201_4B50, 4), le(20, 2), le(20, 2), Data(count: 8), crc, size, size, nameLength, Data(count: 12), le(out.count, 4), n]))
            out.append(join([le(0x0403_4B50, 4), le(20, 2), Data(count: 8), crc, size, size, nameLength, le(0, 2), n, body]))
        }
        let count = le(files.count, 2)
        return join([out, directory, le(0x0605_4B50, 4), Data(count: 4), count, count, le(directory.count, 4), le(out.count, 4), le(0, 2)])
    }

    /// cpio "newc" archive with its end marker.
    static func cpio(_ files: [(String, Data)]) -> Data {
        var d = Data()
        for (name, body) in files + [("TRAILER!!!", Data())] {
            let fields = [1, 0o100755, 0, 0, 1, 0, body.count, 0, 0, 0, 0, name.utf8.count + 1, 0]
            let hex: String = fields.map { String(format: "%08X", $0) }.joined()
            d.append(join([Data("070701".utf8), Data(hex.utf8), Data(name.utf8), Data([0])]))
            while d.count % 4 != 0 { d.append(0) }
            d += body
            while d.count % 4 != 0 { d.append(0) }
        }
        return d
    }

    /// xar archive with stored members; `encoding` lets a test claim any compression.
    static func xar(_ files: [(String, Data)], encoding: String = "application/octet-stream") throws -> Data {
        var heap = Data(), toc = "<?xml version=\"1.0\"?><xar><toc>"
        for (i, f) in files.enumerated() {
            toc += "<file id=\"\(i + 1)\"><name>\(f.0)</name><type>file</type><data><offset>\(heap.count)</offset><length>\(f.1.count)</length>"
            toc += "<size>\(f.1.count)</size><encoding style=\"\(encoding)\"/></data></file>"
            heap += f.1
        }
        toc += "</toc></xar>"
        let deflated = try (Data(toc.utf8) as NSData).compressed(using: .zlib) as Data
        let packed = join([Data([0x78, 0x9C]), deflated, Data(count: 4)])
        return join([Data("xar!".utf8), be(28, 2), be(1, 2), be(packed.count, 8), be(toc.utf8.count, 8), be(0, 4), packed, heap])
    }

    /// Disk image that holds nothing but a licence text.
    static func dmg(licence: Data) throws -> Data {
        let xml = try PropertyListSerialization.data(fromPropertyList: ["resource-fork": ["TEXT": [["Data": licence, "ID": "5000"]]]], format: .xml, options: 0)
        var koly = join([Data("koly".utf8), be(4, 4), be(512, 4), Data(count: 500)])
        koly.replaceSubrange(0xE0..<0xE8, with: be(xml.count, 8))
        return xml + koly
    }

    /// One tar header (no checksum: the reader does not verify it).
    static func tarHeader(_ name: String, size: Data, type: UInt8 = UInt8(ascii: "0")) -> Data {
        var h = Data(count: 512)
        h.replaceSubrange(0..<name.utf8.count, with: Data(name.utf8))
        h.replaceSubrange(124..<(124 + size.count), with: size)
        h[156] = type
        h.replaceSubrange(257..<263, with: Data("ustar\0".utf8))
        return h
    }

    static func tarMember(_ name: String, _ body: Data, type: UInt8 = UInt8(ascii: "0")) -> Data {
        join([tarHeader(name, size: Data(String(body.count, radix: 8).utf8), type: type), body, Data(count: (512 - body.count % 512) % 512)])
    }
}

extension PackageTestCase {
    /// Lowers a cap for one test.
    func with<T>(_ cap: ReferenceWritableKeyPath<CapBox, T>, _ value: T, _ body: () throws -> Void) rethrows {
        let box = CapBox(), old = box[keyPath: cap]
        box[keyPath: cap] = value
        defer { box[keyPath: cap] = old }
        try body()
    }
}

/// Key-path access to the static caps.
final class CapBox {
    var bomItems: Int { get { Caps.bomItems } set { Caps.bomItems = newValue } }
    var cpioEntries: Int { get { Caps.cpioEntries } set { Caps.cpioEntries = newValue } }
    var isoLines: Int { get { Caps.isoLines } set { Caps.isoLines = newValue } }
    var ipaExecutableBytes: Int { get { Caps.ipaExecutableBytes } set { Caps.ipaExecutableBytes = newValue } }
    var bundleFiles: Int { get { Caps.bundleFiles } set { Caps.bundleFiles = newValue } }
}
