import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PackageKit

/// Binary XML, resource tables and protobuf messages built from a few values.
enum AndroidBytes {
    static func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
    static func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16(v >> 16 & 0xFFFF) }

    /// Concatenation; long `+` chains of arrays take the type checker minutes.
    static func join(_ parts: [UInt8]...) -> [UInt8] { parts.flatMap { $0 } }

    /// Chunk: type, header size, total size, rest of the header, body.
    static func chunk(_ type: Int, header: [UInt8] = [], _ body: [UInt8]) -> [UInt8] {
        join(le16(type), le16(8 + header.count), le32(8 + header.count + body.count), header, body)
    }

    /// String pool with any offsets into `data`.
    static func pool(offsets: [Int], data: [UInt8], utf8: Bool = true) -> [UInt8] {
        chunk(0x0001, header: join(le32(offsets.count), le32(0), le32(utf8 ? 0x100 : 0), le32(28 + offsets.count * 4), le32(0)),
              join(offsets.flatMap(le32), data))
    }

    /// One string: both lengths (two bytes each when long), bytes, NUL.
    static func utf8(_ s: String) -> [UInt8] {
        func length(_ n: Int) -> [UInt8] { n > 0x7F ? [UInt8(0x80 | n >> 8), UInt8(n & 0xFF)] : [UInt8(n)] }
        return join(length(s.utf16.count), length(s.utf8.count), Array(s.utf8), [0])
    }

    static func pool(_ strings: [String]) -> [UInt8] {
        var offsets: [Int] = [], data: [UInt8] = []
        for s in strings { offsets.append(data.count); data += utf8(s) }
        return pool(offsets: offsets, data: data)
    }

    /// Element start; attributes are (name id, value id) of string values.
    static func element(_ name: Int, _ attributes: [(Int, Int)] = [], declared: Int? = nil) -> [UInt8] {
        let head = join(le32(-1), le32(name), le16(20), le16(20), le16(declared ?? attributes.count), [UInt8](repeating: 0, count: 6))
        let body = attributes.flatMap { join(le32(-1), le32($0.0), le32($0.1), le16(8), [0, 3], le32($0.1)) }
        return chunk(0x0102, header: join(le32(0), le32(-1)), join(head, body))
    }

    static let endElement = chunk(0x0103, header: join(le32(0), le32(-1)), join(le32(-1), le32(0)))

    static func xml(_ chunks: [[UInt8]]) -> Data { Data(chunk(0x0003, chunks.flatMap { $0 })) }

    /// One configuration of a resource type: (value type, data) for each entry, nil = no entry.
    static func type(_ id: UInt8, density: Int = 0, sparse: Bool = false, values: [(Int, Int)?]) -> [UInt8] {
        var offsets: [UInt8] = [], entries: [UInt8] = []
        var count = 0
        for (i, v) in values.enumerated() {
            if v != nil || !sparse { count += 1 }
            guard let v else { if !sparse { offsets += le32(-1) }; continue }
            offsets += sparse ? join(le16(i), le16(entries.count / 4)) : le32(entries.count)
            entries += join(le16(8), le16(0), le32(0), le16(8), [0, UInt8(v.0)], le32(v.1))
        }
        let config = join(le32(16), le32(0), le32(0), le16(0), le16(density))
        return chunk(0x0201, header: join([id, sparse ? 1 : 0, 0, 0], le32(count), le32(36 + offsets.count), config), join(offsets, entries))
    }

    static func table(strings: [String], types: [[UInt8]]) -> Data {
        let package = chunk(0x0200, header: join(le32(0x7F), [UInt8](repeating: 0, count: 276)), types.flatMap { $0 })
        return Data(chunk(0x0002, header: le32(1), join(pool(strings), package)))
    }

    /// Protobuf field with bytes.
    static func field(_ n: Int, _ body: [UInt8]) -> [UInt8] {
        var length: [UInt8] = [], v = body.count
        repeat { length.append(UInt8(v & 0x7F) | (v > 0x7F ? 0x80 : 0)); v >>= 7 } while v > 0
        return join([UInt8(n << 3 | 2)], length, body)
    }
    static func field(_ n: Int, _ s: String) -> [UInt8] { field(n, Array(s.utf8)) }
}

/// Work and memory stay in proportion to a file: repeated and overlapping items are read once, lists
/// are only prepared as far as they are shown.
final class BudgetTests: PackageTestCase {
    typealias A = AndroidBytes

    // MARK: Android

    func testStringPoolDecodesOnePlaceOnce() throws {
        let long = String(repeating: "x", count: 0x7FFF)
        let bytes = A.pool(offsets: Array(repeating: 0, count: 5000), data: A.utf8(long))
        let (pool, size) = try ResStringPool.parse(ByteReader(Data(bytes)), at: 0)
        XCTAssertEqual(size, bytes.count)
        XCTAssertEqual(pool.decodedBytes, 0, "nothing is decoded before it is asked for")
        for i in 0..<5000 as Range<UInt32> { XCTAssertEqual(pool[i]?.utf8.count, 0x7FFF) }
        XCTAssertEqual(pool.decodedBytes, 0x7FFF)
        XCTAssertNil(pool[5000])
    }

    func testStringPoolStopsAtItsBudget() throws {
        // Every byte is "A" (65), so a string of 65 bytes starts at every offset.
        let bytes = A.pool(offsets: Array(0..<100), data: [UInt8](repeating: 65, count: 400))
        let (pool, _) = try ResStringPool.parse(ByteReader(Data(bytes)), at: 0, maxBytes: 650)
        for i in 0..<10 as Range<UInt32> { XCTAssertEqual(pool[i]?.count, 65) }
        XCTAssertNil(pool[10])
        XCTAssertEqual(pool.decodedBytes, 650)
        XCTAssertEqual(pool[3]?.count, 65, "decoded strings stay")
        // Without a limit of its own a pool decodes at most four times its size.
        let (free, _) = try ResStringPool.parse(ByteReader(Data(bytes)), at: 0)
        for i in 0..<100 as Range<UInt32> { _ = free[i] }
        XCTAssertLessThanOrEqual(free.decodedBytes, 4 * bytes.count)
    }

    func testStringPoolEncodings() throws {
        let texts = ["", "label", "çğş", String(repeating: "ü", count: 200)]
        let (utf8, _) = try ResStringPool.parse(ByteReader(Data([9, 9] + A.pool(texts))), at: 2)
        XCTAssertEqual((0..<4).map { utf8[$0] }, texts)
        var offsets: [Int] = [], data: [UInt8] = []
        for t in texts { offsets.append(data.count); data += A.join(A.le16(t.utf16.count), t.utf16.flatMap { A.le16(Int($0)) }, [0, 0]) }
        let (utf16, _) = try ResStringPool.parse(ByteReader(Data(A.pool(offsets: offsets, data: data, utf8: false))), at: 0)
        XCTAssertEqual((0..<4).map { utf16[$0] }, texts)
        // An offset behind the pool is an empty string, a cut one is missing.
        let (odd, _) = try ResStringPool.parse(ByteReader(Data(A.pool(offsets: [9999, 1], data: [1, 1]))), at: 0)
        XCTAssertEqual(odd[0], "")
        XCTAssertNil(odd[1])
    }

    func testAttributesStayInsideTheirElement() throws {
        let pool = A.pool(["manifest", "package", "a.b"])
        let root = try AXML.parse(A.xml([pool, A.element(0, [(1, 2)], declared: 1000), A.element(0, [(1, 2)]), A.endElement, A.endElement]))
        XCTAssertEqual(root.attributes.count, 1)
        XCTAssertEqual(root.attr("package")?.text, "a.b")
        XCTAssertEqual(root.children.count, 1)
    }

    func testResourceTableLookups() throws {
        let png = (0..<3).map { "res/icon-\($0).png" }
        for sparse in [false, true] {
            let types = [A.type(2, density: 160, sparse: sparse, values: [nil, (3, 0), nil, (3, 1)]),
                         A.type(2, density: 480, sparse: sparse, values: [nil, (3, 2)]),
                         A.type(2, density: 640, sparse: sparse, values: [nil, (3, 0)]),
                         A.type(3, sparse: sparse, values: [(1, 0x7F02_0001), (3, 3)])]
            let t = try ResourceTable.parse(A.table(strings: png + ["Label"], types: types))
            XCTAssertEqual(t.files(0x7F02_0001), [png[0], png[2]], "highest density first, each file once")
            XCTAssertEqual(t.files(0x7F02_0003), [png[1]])
            XCTAssertEqual(t.files(0x7F03_0000), [png[0], png[2]], "through a reference")
            XCTAssertEqual(t.string(0x7F03_0001), "Label")
            for missing in [0x7F02_0000, 0x7F02_0002, 0x7F02_0004, 0x7F04_0000, 0x7E02_0001] as [UInt32] { XCTAssertNil(t.string(missing)) }
        }
    }

    func testResourceFilesAreLimited() throws {
        let names = (0..<100).map { "res/\($0).png" }
        let t = try ResourceTable.parse(A.table(strings: names, types: (0..<100).map { A.type(2, density: 100 + $0, values: [(3, $0)]) }))
        XCTAssertEqual(t.files(0x7F02_0000), Array(names.reversed().prefix(Caps.iconCandidates)))
    }

    func testManifestListsAreCountedNotRepeated() {
        let root = AndroidXMLElement(name: "manifest")
        for i in 0..<1000 {
            for tag in ["uses-permission", "uses-feature"] {
                let e = AndroidXMLElement(name: tag)
                e.attributes = [("name", .string("p\(i)"))]
                root.children.append(e)
            }
        }
        let app = AndroidInspector.read(manifest: root)
        XCTAssertEqual(app.permissions, (0..<Caps.listItems).map { "p\($0)" })
        XCTAssertEqual(app.features.count, Caps.listItems)
        XCTAssertEqual([app.morePermissions, app.moreFeatures], [600, 600])
        let text = AndroidInspector.report(app, kind: "k", fileName: "f").plainText
        XCTAssertTrue(text.contains(Loc.more(600)))
    }

    func testProtoManifestStopsAtItsNodeLimit() throws {
        let attribute = A.field(4, A.join(A.field(2, "name"), A.field(3, "v")))
        let child = A.field(5, A.field(1, A.join(A.field(3, "child"), attribute)))
        let children: [UInt8] = (0..<50).flatMap { _ in child }
        let data = Data(A.field(1, A.join(A.field(3, "manifest"), children)))
        XCTAssertEqual(try ProtoXML.parse(data).children.count, 50)
        let some = try ProtoXML.parse(data, maxNodes: 21)       // the root and ten children with one attribute
        XCTAssertEqual(some.name, "manifest")
        XCTAssertEqual(some.children.count, 10)
        XCTAssertTrue(some.children.allSatisfy { $0.attr("name")?.text == "v" })
    }

    func testProtoTableReadsWantedResources() throws {
        func entry(_ name: String, _ value: String) -> [UInt8] {
            let config: [UInt8] = A.field(6, A.field(2, A.field(4, A.field(2, A.field(1, value)))))
            return A.field(3, A.join(A.field(2, name), config))
        }
        let entries: [UInt8] = (0..<20).flatMap { entry("s\($0)", "value \($0)") }
        let type = A.field(3, A.join(A.field(2, "string"), entries))
        let data = Data(A.field(2, type))
        XCTAssertEqual(try ProtoXML.resourceTable(data).count, 20)
        let some = try ProtoXML.resourceTable(data, wanted: ["string/s7", "string/none"])
        XCTAssertEqual(some.keys.sorted(), ["string/s7"])
        XCTAssertEqual(some["string/s7"]?.strings, ["value 7"])
    }

    // MARK: Apple

    func testIconNamesAreListedOnce() {
        let many = Array(repeating: "AppIcon", count: 50_000) + ["Other", String(repeating: "n", count: 300), "Other"]
        XCTAssertEqual(AppleInspector.iconNames(["CFBundleIconFiles": many, "CFBundleIconFile": "Single"]), ["Other", "Single", "AppIcon"])
        let primary = ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["Icon60x60"], "CFBundleIconName": "Icon"] as [String: Any]]
        XCTAssertEqual(AppleInspector.iconNames(["CFBundleIcons": primary, "CFBundleIcons~ipad": primary]), ["Icon60x60", "Icon", "AppIcon"])
        let distinct = AppleInspector.iconNames(["CFBundleIconFiles": (0..<1000).map { "i\($0)" }])
        XCTAssertEqual(distinct.count, Caps.iconNames)
        XCTAssertEqual(distinct.last, "AppIcon")
        XCTAssertEqual(AppleInspector.iconNames([:]), ["AppIcon"])
    }

    func testIconCandidatesAreRankedOnce() {
        let dir = "Payload/A.app/"
        let names = ["AppIcon29x29.png", "AppIcon60x60@2x.png", "AppIcon60x60@3x.png", "AppIcon76x76@2x~ipad.png", "Other.png", "Sub/AppIcon99x99.png", "AppIcon.car"].map { dir + $0 }
        let ranked = AppleInspector.iosIconCandidates(names: names + names, appDir: dir, bases: ["AppIcon60x60", "AppIcon", "App"])
        XCTAssertEqual(ranked, [2, 3, 1, 0].map { names[$0] })
        // More digits than an Int can multiply.
        XCTAssertEqual(AppleInspector.iosIconCandidates(names: ["AppIcon9223372036854775807@3x.png"], appDir: "", bases: ["AppIcon"]).count, 1)
    }

    func testIconSearchReadsAFewFiles() throws {
        let png = NSMutableData()
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
        CGImageDestinationFinalize(dest)
        let names = (1...500).map { "AppIcon\($0).png" }
        var read: [String] = []
        XCTAssertNil(AppleInspector.iosIcon(info: [:], names: names, appDir: "") { read.append($0); return Data([1]) })
        XCTAssertEqual(read, Array(names.reversed().prefix(Caps.iconCandidates)))
        // The largest one that decodes.
        let icon = AppleInspector.iosIcon(info: [:], names: names, appDir: "") { $0 == "AppIcon490.png" ? png as Data : Data([1]) }
        XCTAssertEqual(icon?.width, 8)
    }

    func testSharedURLSchemeListsAreCounted() {
        let type: NSDictionary = ["CFBundleURLSchemes": (0..<1000).map { "s\($0)" }]
        let s = AppleInspector.urlSchemeSection(["CFBundleURLTypes": Array(repeating: type, count: 1000)])
        XCTAssertEqual(s.items, (0..<Caps.listItems).map { "s\($0)" })
        XCTAssertEqual(s.moreItems, 1_000_000 - Caps.listItems)
        let small = AppleInspector.urlSchemeSection(["CFBundleURLTypes": [["CFBundleURLSchemes": ["a", "b"]], ["CFBundleURLName": "x"], ["CFBundleURLSchemes": ["c"]]]])
        XCTAssertEqual(small.items, ["a", "b", "c"])
        XCTAssertEqual(small.moreItems, 0)
    }

    func testLargePlistDictionariesAreOnlyCounted() {
        func dict(_ n: Int) -> [String: Any] { Dictionary(uniqueKeysWithValues: (0..<n).map { ("k\($0)", $0) }) }
        XCTAssertEqual(Plist.summary(dict(2)), "{k0: 0, k1: 1}")
        XCTAssertEqual(Plist.summary(dict(Plist.maxKeys)), "{k0: 0, k1: 1, k10: 10, k100: 100, k1000: 1000, k1001: 1001, …}")
        XCTAssertEqual(Plist.summary(dict(Plist.maxKeys + 1)), "{\(Plist.maxKeys + 1)}")
    }

    func testCleanLooksAtTheBeginningOnly() {
        let long = String(repeating: "a", count: 3 * Caps.cleanBytes)
        XCTAssertEqual(Fmt.clean(long, max: 10), "aaaaaaaaaa…")
        XCTAssertEqual(Fmt.clean("https://u:p@h/" + long, max: 20), "https://•••@h/aaaaaa…")
        XCTAssertEqual(Fmt.clean("https://u:\(long)@h/x"), "https://•••@", "the cut is inside the password")
    }

    func testMaskingKeepsLongNamesAndSchemes() {
        let run = String(repeating: "a", count: 200)
        XCTAssertEqual(Secrets.maskURLs("\(run)://u:p@h/x"), "\(run)://•••@h/x")
        XCTAssertEqual(Secrets.maskURLs("a\(String(repeating: "0", count: 100))://u:p@h/x"), "a\(String(repeating: "0", count: 100))://•••@h/x")
        XCTAssertEqual(Secrets.maskURLs("1+https://u:p@h/x git+ssh://git@h/x"), "1+https://•••@h/x git+ssh://git@h/x")
        XCTAssertEqual(Secrets.maskURLs("https://h/?\(run)token\(run)=abc&b=c"), "https://h/?\(run)token\(run)=•••&b=c")
        XCTAssertEqual(Secrets.maskURLs("https://h/?token=&my.api-key=x;TOKENTOKEN=y#z"), "https://h/?token=&my.api-key=•••;TOKENTOKEN=•••#z")
        XCTAssertEqual(Secrets.maskURLs("https://h/?tokentoken"), "https://h/?tokentoken")
    }
}
