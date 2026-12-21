import XCTest
@testable import DesignKit

final class MarkupTests: XCTestCase {
    private func trace(_ s: String) -> [String] {
        var out: [String] = []
        Markup.scan(Array(s.utf8)) { ev in
            switch ev {
            case .start(let t): out.append("<\(t.qname)>")
            case .end(let q, _): out.append("</\(q)>")
            case .text(let t): out.append(t)
            }
            return true
        }
        return out
    }

    func testEventsAndAttributes() {
        XCTAssertEqual(trace("<a><B x='1'/>hi</a>"), ["<a>", "<b>", "</b>", "hi", "</a>"])
        Markup.scan(Array("<n:t n:a='1 &amp; 2' b=\"x>y\" c/>".utf8)) { ev in
            if case .start(let t) = ev {
                XCTAssertEqual(t.name, "t")
                XCTAssertEqual(t.attribute("a"), "1 & 2")
                XCTAssertEqual(t.attribute(qualified: "n:a"), "1 & 2")
                XCTAssertEqual(t.attribute("b"), "x>y")
                XCTAssertNil(t.attribute("zzz"))
            }
            return true
        }
    }

    /// DTDs are skipped whole: an internal entity must never expand and an external one never load.
    func testDoctypeEntitiesAreNeverExpanded() {
        let s = "<!DOCTYPE d [<!ENTITY x \"BOOM\"><!ENTITY f SYSTEM \"file:///etc/hosts\">]><d>&x;&f;</d>"
        XCTAssertEqual(trace(s), ["<d>", "&x;&f;", "</d>"])
    }

    func testCommentsCDATAAndInstructionsAreHandled() {
        XCTAssertEqual(trace("<?xml version='1.0'?><d><!-- <no/> --><![CDATA[a<b&amp;]]></d>"), ["<d>", "a<b&amp;", "</d>"])
    }

    func testScriptContentsAreDroppedButNamespacedStyleIsNot() {
        XCTAssertEqual(trace("<p><script>if (a<b) { x('<i>') }</script>ok</p>"), ["<p>", "<script>", "</script>", "ok", "</p>"])
        // Regression: OpenDocument's <style:style> is an ordinary element with children.
        XCTAssertEqual(trace("<style:style><style:text-properties/></style:style>"),
                       ["<style:style>", "<style:text-properties>", "</style:text-properties>", "</style:style>"])
    }

    func testEntities() {
        func d(_ s: String) -> String { Markup.decodeText(ArraySlice(s.utf8)) }
        XCTAssertEqual(d("&lt;&amp;&gt;&#65;&#x1F600;"), "<&>A\u{1F600}")
        XCTAssertEqual(d("&unknown; & &;"), "&unknown; & &;")
        XCTAssertEqual(d("&#0;&#xD800;&#x110000;"), "\u{FFFD}\u{FFFD}\u{FFFD}")
        for (name, value) in [("nbsp", 160), ("times", 215), ("divide", 247), ("yuml", 255), ("euro", 0x20AC), ("mdash", 0x2014), ("hellip", 0x2026), ("alpha", 0x3B1), ("omega", 0x3C9)] {
            XCTAssertEqual(HTMLEntities.table[name], UInt32(value), name)
        }
    }

    func testEncodings() {
        XCTAssertEqual(String(decoding: Markup.utf8Bytes("<a>ğ</a>".data(using: .utf16)!), as: UTF8.self), "<a>ğ</a>")
        let latin = "<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><a>é</a>".data(using: .isoLatin1)!
        XCTAssertTrue(String(decoding: Markup.utf8Bytes(latin), as: UTF8.self).contains("é"))
        XCTAssertEqual(Markup.utf8Bytes(Data([0xEF, 0xBB, 0xBF, 0x3C])), [0x3C])
    }

    func testTruncatedInputEnds() {
        let s = Array("<a b='c'><!-- x --><![CDATA[y]]></a><!DOCTYPE q [ <".utf8)
        for n in 0...s.count { Markup.scan(Array(s[0..<n])) { _ in true } }
    }

    func testEventLimitStops() {
        let s = Array(String(repeating: "<a>", count: 1000).utf8)
        XCTAssertFalse(Markup.scan(s, maxEvents: 10) { _ in true })
    }
}

final class SupportTests: XCTestCase {
    override class func setUp() { L10n.languageOverride = "en" }

    func testResolveStaysInsideThePackage() {
        XCTAssertEqual(PackageReader.resolve("../images/fig%201.png", relativeTo: "OEBPS/text/ch.xhtml"), "OEBPS/images/fig 1.png")
        XCTAssertEqual(PackageReader.resolve("ch2.xhtml#top", relativeTo: "OEBPS/ch1.xhtml"), "OEBPS/ch2.xhtml")
        XCTAssertNil(PackageReader.resolve("../../../etc/passwd", relativeTo: "OEBPS/ch1.xhtml"))
        XCTAssertNil(PackageReader.resolve("https://example.com/x.png", relativeTo: "a.xhtml"))
        XCTAssertNil(PackageReader.resolve("data:image/png;base64,AAAA", relativeTo: "a.xhtml"))
        XCTAssertNil(PackageReader.resolve("file:///etc/hosts", relativeTo: "a.xhtml"))
    }

    func testShortDate() {
        let istanbul = TimeZone(identifier: "Europe/Istanbul")!
        XCTAssertEqual(L10n.shortDate("2026-12-19T22:50:38Z", timeZone: istanbul), "2026-12-20 01:50", "UTC becomes local time")
        XCTAssertEqual(L10n.shortDate("2026-12-19T22:50:38.123456Z", timeZone: istanbul), "2026-12-20 01:50")
        XCTAssertEqual(L10n.shortDate("2026-03-01T09:30:00+01:00", timeZone: istanbul), "2026-03-01 09:30")
        XCTAssertEqual(L10n.shortDate("2026-12-01T08:05:30.123", timeZone: istanbul), "2026-12-01 08:05")
        XCTAssertEqual(L10n.shortDate("2026"), "2026")
        XCTAssertEqual(L10n.shortDate("9999-99-99T99:99:99Z"), "9999-99-99 99:99")
    }

    /// Superscript is raised, and line breaks do not start a new paragraph.
    func testRunRendering() {
        let s = DocRenderer.attributed([.paragraph([DocRun("x"), DocRun("2", raised: 1), DocRun(" a\nb")], .body)])
        XCTAssertEqual(s.string, "x2 a\u{2028}b\n")
        XCTAssertGreaterThan(s.attribute(.baselineOffset, at: 1, effectiveRange: nil) as? CGFloat ?? 0, 0)
        XCTAssertNil(s.attribute(.baselineOffset, at: 0, effectiveRange: nil))
    }

    func testByteReaderBounds() throws {
        var r = ByteReader([1, 2, 3])
        XCTAssertEqual(try r.u16le(), 0x0201)
        XCTAssertThrowsError(try r.u32le())
        XCTAssertThrowsError(try r.take(-1))
        XCTAssertThrowsError(try r.skip(Int.max))
        XCTAssertEqual(try r.u8(), 3)
        XCTAssertTrue(r.atEnd)
    }

    func testByteIndexBounds() {
        let b: [UInt8] = [1, 2, 3, 1, 2]
        XCTAssertEqual(b.byteIndex(of: [1, 2]), 0)
        XCTAssertEqual(b.byteIndex(of: [1, 2], from: 1), 3)
        XCTAssertNil(b.byteIndex(of: [1, 2], from: 1, limit: 4), "a match may not pass the limit")
        XCTAssertEqual(b.byteIndex(of: [2], from: -5), 1)
        for (n, f) in [([], 0), ([9], 0), ([1], 5), ([1], 99), ([1, 2, 3, 1, 2, 3], 0)] as [([UInt8], Int)] { XCTAssertNil(b.byteIndex(of: n, from: f)) }
        XCTAssertNil([UInt8]().byteIndex(of: [1]))
    }

    func testBinaryPlistMatchesFoundation() throws {
        let src: [String: Any] = ["s": "ğüş", "a": ["x", 5, -3, 2.5, true], "d": Data([1, 2, 3]), "n": ["k": "v"], "ascii": "plain"]
        let data = try PropertyListSerialization.data(fromPropertyList: src, format: .binary, options: 0)
        let v = try BinaryPlist.parse(data)
        XCTAssertEqual(v["s"]?.string, "ğüş")
        XCTAssertEqual(v["ascii"]?.string, "plain")
        XCTAssertEqual(v["n"]?["k"]?.string, "v")
        XCTAssertEqual(v["a"]?.array?.compactMap(\.number).prefix(3), [5, -3, 2.5])
        XCTAssertThrowsError(try BinaryPlist.parse(Data("not a plist".utf8)))
        for n in stride(from: 0, to: data.count, by: 1) { _ = try? BinaryPlist.parse(data.prefix(n)) }
    }

    /// An array that contains itself must stop at the depth limit instead of recursing forever.
    func testBinaryPlistSelfReferenceStops() {
        var d = Data("bplist00".utf8)
        d.append(contentsOf: [0xA1, 0x00])                // object 0: array with one reference to object 0
        d.append(8)                                       // offset table: object 0 at 8
        d.append(contentsOf: [0, 0, 0, 0, 0, 0, 1, 1])    // offset size 1, reference size 1
        for v in [1, 0, 10] { d.append(contentsOf: (0..<8).map { UInt8((UInt64(v) >> UInt64(56 - 8 * $0)) & 0xFF) }) }
        XCTAssertThrowsError(try BinaryPlist.parse(d))
    }

    /// One 2 MB object referenced 20,000 times, then 40 objects that overlap in the same bytes.
    func testBinaryPlistAmplificationIsBounded() throws {
        func be(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * (n - 1 - $0))) } }
        let size = 2 * 1024 * 1024
        func bomb(references: [Int], blobs: Int) -> Data {
            var out = Array("bplist00".utf8), offsets: [Int] = []
            offsets.append(out.count); out += [0xAF, 0x12] + be(references.count, 4) + references.flatMap { be($0, 4) }
            for _ in 0..<blobs { offsets.append(out.count); out += [0x4F, 0x12] + be(size, 4) }
            out += [UInt8](repeating: 0x61, count: size + 6 * blobs)
            for _ in 0..<10_000 { offsets.append(out.count); out.append(0x09) } // the reader allows 4 references per object
            let table = out.count
            out += offsets.flatMap { be($0, 4) } + [0, 0, 0, 0, 0, 0, 4, 4] + be(offsets.count, 8) + be(0, 8) + be(table, 8)
            return Data(out)
        }
        let shared = bomb(references: [Int](repeating: 1, count: 20_000), blobs: 1)
        let a = try bounded("plist with 20,000 references to 2 MB") { XCTAssertEqual(try BinaryPlist.parse(shared).array?.count, 20_000) }
        let overlapping = bomb(references: Array(1...40), blobs: 40)
        let b = try bounded("plist with 40 overlapping 2 MB objects") { XCTAssertThrowsError(try BinaryPlist.parse(overlapping)) }
        for r in [a, b] {
            XCTAssertLessThan(r.seconds, 1)
            XCTAssertLessThan(r.megabytes, 300)
        }
    }

    /// Text of any length is checked, and so is a key whose line breaks the format dropped.
    func testDocumentSecrets() {
        let label = "RSA " + "PRIVATE KEY-----", body = "MIIEsyntheticFAKE0123"
        let key = "-----BEGIN \(label)\n\(body)\n-----END \(label)"
        func secret(_ s: String) -> Bool { DocSecret.isSecret(fileName: "notes.odt", text: s) }
        XCTAssertTrue(secret(key))
        for n in stride(from: 15_900, to: 33_200, by: 173) { XCTAssertTrue(secret(String(repeating: "x", count: n) + "\n" + key), "key after \(n) bytes") }
        XCTAssertTrue(DocSecret.hasCollapsedKey(Data("text -----BEGIN \(label) \(body) -----END \(label)".utf8)))
        XCTAssertFalse(DocSecret.hasCollapsedKey(Data("The line -----BEGIN \(label) starts a key file. Keep it safe.".utf8)))
        XCTAssertFalse(secret(String(repeating: "An ordinary sentence about keys.\n", count: 3000)))
    }

    /// Cells are narrowed before columns are dropped, and the caller learns how many are shown.
    func testGridFitsALine() {
        let row = (1...8).map { "Column number \($0)" }
        let free = DocBlocks.grid([row, ["a"]])
        XCTAssertEqual(free.columns, 8)
        XCTAssertTrue(free.text.contains("Column number 8"))
        let tight = DocBlocks.grid([row, ["a"]], maxLineWidth: 80)
        XCTAssertEqual(tight.columns, 8)
        XCTAssertTrue(tight.text.split(separator: "\n").allSatisfy { $0.count <= 80 })
        XCTAssertTrue(tight.text.contains("Column…"))
        let cut = DocBlocks.grid([row], maxLineWidth: 30)
        XCTAssertEqual(cut.columns, 4)
        XCTAssertTrue(DocRenderer.attributed([.table([(0..<60).map { "Cell \($0)" }], header: false)]).string.contains("Preview shows the first"))
        XCTAssertEqual(DocBlocks.gridText([["a\nb", "", "c "], ["1"]]), "a b │   │ c\n1   │   │")
        XCTAssertEqual(DocBlocks.gridText([]), "")
    }

    func testDeadlineStopsAScan() {
        let s = Array(String(repeating: "<a>", count: 5000).utf8)
        XCTAssertTrue(Markup.scan(s, deadline: .after(60)) { _ in true })
        XCTAssertFalse(Markup.scan(s, deadline: .after(0)) { _ in true })
        XCTAssertFalse(Deadline.never.expired)
    }

    func testInflateRejectsBombsAndJunk() throws {
        let gz = try Data(contentsOf: fixture("sample.graffle"))
        XCTAssertNoThrow(try Inflate.gzip([UInt8](gz), maxOutput: 1 << 20))
        XCTAssertThrowsError(try Inflate.gzip([UInt8](gz), maxOutput: 100))
        XCTAssertThrowsError(try Inflate.gzip([0x1F, 0x8B, 8, 0], maxOutput: 100))
        XCTAssertNil(ImageDecode.image(Data("nope".utf8), maxPixel: 64))
    }
}
