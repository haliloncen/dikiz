import Core
import CoreGraphics
import ImageIO
import XCTest
@testable import RenderKit

final class SourcePictureTests: XCTestCase {
    /// A PNG file with the chunks that describe the picture and no pixels. ImageIO wants at least a thousandth of the
    /// pixel data, so there is padding.
    static func png(_ width: Int, _ height: Int, bits: UInt8 = 8, colour: UInt8 = 2, interlaced: Bool = false, animated: Bool = false) -> Data {
        func be(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 255), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)] }
        func chunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
            let checked = Array(type.utf8) + body
            var crc: UInt32 = 0xFFFF_FFFF
            for b in checked {
                crc ^= UInt32(b)
                for _ in 0..<8 { crc = crc & 1 == 1 ? crc >> 1 ^ 0xEDB8_8320 : crc >> 1 }
            }
            return be(body.count) + checked + be(Int(~crc))
        }
        var out: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        out += chunk("IHDR", be(width) + be(height) + [bits, colour, 0, 0, interlaced ? 1 : 0])
        if animated { out += chunk("acTL", be(1) + be(0)) }
        if colour == 3 { out += chunk("PLTE", [0, 0, 0, 255, 255, 255]) }
        out += chunk("IDAT", [0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]) + chunk("IEND", [])
        return Data(out) + Data(count: width * height / 250)
    }

    /// A real picture, blue on the left and orange on the right.
    static func picture(_ width: Int, _ height: Int, type: String = "public.png", options: [CFString: Any] = [:], alpha: Bool = false) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue))
        context.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 1, green: 0.6, blue: 0, alpha: alpha ? 0.5 : 1))
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        let out = NSMutableData()
        let to = try XCTUnwrap(CGImageDestinationCreateWithData(out, type as CFString, 1, nil))
        CGImageDestinationAddImage(to, try XCTUnwrap(context.makeImage()), options as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(to))
        return out as Data
    }

    static func url(_ data: Data, _ type: String = "image/png") -> String { "data:\(type);base64,\(data.base64EncodedString())" }

    // MARK: Picture

    func testAnimatedPictureLargerThanTheLimitIsRefusedFromItsHeader() {
        let data = Self.png(24_000, 24_000, animated: true)
        XCTAssertEqual(SourcePicture.pixelSize(data)?.width, 24_000)
        XCTAssertThrowsError(try SourcePicture.open(data)) { XCTAssertEqual($0 as? SourcePicture.Failure, .tooLarge(width: 24_000, height: 24_000)) }
        XCTAssertNoThrow(try SourcePicture.open(Self.png(8192, 8192, animated: true)))
        XCTAssertThrowsError(try SourcePicture.open(Self.png(8193, 8192, animated: true)))
    }

    func testPlainPNGHasItsOwnLimit() {
        XCTAssertNoThrow(try SourcePicture.open(Self.png(20_000, Limits.pngMaxPixels / 20_000)))
        XCTAssertThrowsError(try SourcePicture.open(Self.png(20_000, Limits.pngMaxPixels / 20_000 + 1)))
    }

    func testPixelLimitIsInclusive() throws {
        let data = try Self.picture(100, 80)
        XCTAssertNoThrow(try SourcePicture.open(data, maxPixels: 8000))
        XCTAssertThrowsError(try SourcePicture.open(data, maxPixels: 7999)) { XCTAssertEqual($0 as? SourcePicture.Failure, .tooLarge(width: 100, height: 80)) }
    }

    func testByteLimitCountsTheDepth() throws {
        func opens(_ data: Data, _ maxBytes: Int) -> Bool { (try? SourcePicture.open(data, maxBytes: maxBytes)) != nil }
        XCTAssertTrue(opens(Self.png(100, 80, interlaced: true), 32_000))
        XCTAssertFalse(opens(Self.png(100, 80, interlaced: true), 31_999))
        XCTAssertTrue(opens(Self.png(100, 80, bits: 16, interlaced: true), 64_000))
        XCTAssertFalse(opens(Self.png(100, 80, bits: 16, interlaced: true), 63_999))
        XCTAssertTrue(opens(Self.png(100, 80), 1), "read row by row")
    }

    func testLayouts() throws {
        func layout(_ data: Data) throws -> SourcePicture.Layout { try SourcePicture.read(data).layout }
        XCTAssertEqual(try layout(Self.png(9, 9)), .streamed)
        XCTAssertEqual(try layout(Self.png(9, 9, bits: 16, colour: 6)), .streamed)
        XCTAssertEqual(try layout(Self.png(9, 9, colour: 3)), .whole(4))
        XCTAssertEqual(try layout(Self.png(9, 9, bits: 1, colour: 0)), .whole(1))
        XCTAssertEqual(try layout(Self.png(9, 9, interlaced: true)), .whole(4))
        XCTAssertEqual(try layout(Self.png(9, 9, animated: true)), .whole(8))
        XCTAssertEqual(try layout(Self.picture(40, 40, type: "public.jpeg")), .streamed)
        XCTAssertEqual(try layout(Self.picture(40, 40, type: "public.tiff")), .streamed)
        XCTAssertEqual(try layout(Self.picture(40, 40, type: "com.compuserve.gif")), .whole(8))
        XCTAssertEqual(try layout(Self.picture(40, 40, options: [kCGImagePropertyOrientation: 6])), .whole(4))
    }

    /// Tag, type, count, value of the entries a TIFF directory needs for the decision.
    func testTIFFWithTilesOrPlanesIsDecodedAsAWhole() {
        func tiff(_ entries: [(UInt16, UInt32)]) -> Data {
            func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 255), UInt8(v >> 8)] }
            func le32(_ v: UInt32) -> [UInt8] { le16(UInt16(v & 0xFFFF)) + le16(UInt16(v >> 16)) }
            return Data([0x49, 0x49, 42, 0, 8, 0, 0, 0] + le16(UInt16(entries.count)) + entries.flatMap { le16($0.0) + le16(3) + le32(1) + le32($0.1) })
        }
        XCTAssertEqual(PictureHeader.tiff(tiff([(258, 8), (284, 1)]), depth: 8, upright: true), .streamed)
        XCTAssertEqual(PictureHeader.tiff(tiff([(258, 8), (284, 2)]), depth: 8, upright: true), .whole(4))
        XCTAssertEqual(PictureHeader.tiff(tiff([(258, 8), (322, 256)]), depth: 8, upright: true), .whole(4))
        XCTAssertEqual(PictureHeader.tiff(tiff([(258, 1)]), depth: 1, upright: true), .whole(1))
        XCTAssertEqual(PictureHeader.tiff(tiff([(258, 32)]), depth: 32, upright: true), .whole(12))
        XCTAssertEqual(PictureHeader.tiff(tiff([(258, 8)]).prefix(12), depth: 8, upright: true), .whole(4), "cut off")
        XCTAssertEqual(PictureHeader.tiff(Data(), depth: 8, upright: true), .whole(4))
    }

    func testSizesThatDoNotFitANumberAreTooLarge() {
        XCTAssertEqual(SourcePicture.size(Int.max, 2), Int.max)
        XCTAssertEqual(SourcePicture.size(1 << 31, 1 << 31, bytes: 8), Int.max)
        XCTAssertEqual(SourcePicture.size(3, 5, bytes: 4), 60)
    }

    func testUnreadableData() {
        for data in [Data(), Data("no picture".utf8), Self.png(0, 10), Self.png(8, 8).prefix(20)] {
            XCTAssertThrowsError(try SourcePicture.open(data)) { XCTAssertEqual($0 as? SourcePicture.Failure, .unreadable) }
        }
        XCTAssertThrowsError(try SourcePicture.open(try Self.picture(8, 8), index: 1))
    }

    func testOrdinaryPicturesDecode() throws {
        for type in ["public.png", "public.jpeg", "public.tiff", "com.compuserve.gif", "public.heic"] {
            let picture = try SourcePicture.open(try Self.picture(600, 300, type: type))
            XCTAssertEqual([picture.width, picture.height, picture.frames], [600, 300, 1], type)
            let small = try XCTUnwrap(picture.thumbnail(maxPixel: 100), type)
            XCTAssertEqual([small.width, small.height], [100, 50], type)
            XCTAssertEqual(picture.image()?.width, 600, type)
        }
        XCTAssertNil(try SourcePicture.open(try Self.picture(600, 300)).image(maxBytes: 600 * 300 * 4 - 1))
    }

    /// Over the limit, the small version a HEIF file carries is used; the main picture is not decoded.
    func testStoredSmallVersionOfATooLargePicture() throws {
        let data = try Self.picture(3000, 2000, type: "public.heic", options: [kCGImageDestinationEmbedThumbnail: true])
        let picture = try SourcePicture.open(data, maxPixels: 5_999_999)
        XCTAssertTrue(picture.embeddedOnly)
        XCTAssertLessThan(try XCTUnwrap(picture.thumbnail(maxPixel: 2000)).width, 1000)
        XCTAssertNil(picture.image())
        XCTAssertFalse(try SourcePicture.open(data).embeddedOnly)
        XCTAssertThrowsError(try SourcePicture.open(try Self.picture(3000, 2000, type: "public.heic"), maxPixels: 5_999_999))
    }

    // MARK: Budget of a document

    func testLaterPicturesGetSmallerAndThenStop() throws {
        let data = try Self.picture(1000, 1000)
        let one = 1001 * 1001 * 4
        let budget = PictureBudget(bytes: one * 4)
        var sides: [Int] = []
        while let image = budget.thumbnail(data, maxPixel: 2048), sides.count < 50 { sides.append(image.width) }
        XCTAssertEqual(Array(sides.prefix(4)), [1000, 1000, 1000, 512])
        XCTAssertLessThan(sides.count, 9)
        XCTAssertEqual(Set(sides.dropFirst(3)), [512])
    }

    func testDecodingWorkIsBounded() throws {
        let png = try Self.picture(1000, 1000), jpeg = try Self.picture(1000, 1000, type: "public.jpeg")
        let budget = PictureBudget(work: 2_000_000)
        XCTAssertNotNil(budget.thumbnail(png, maxPixel: 64))
        XCTAssertNotNil(budget.thumbnail(png, maxPixel: 64))
        XCTAssertNil(budget.thumbnail(png, maxPixel: 64))
        XCTAssertNotNil(PictureBudget(work: 125_000).thumbnail(jpeg, maxPixel: 64))
        XCTAssertNil(PictureBudget(work: 124_999).thumbnail(jpeg, maxPixel: 64))
    }

    // MARK: Pictures inside SVG and HTML

    private func svg(_ hrefs: [String]) -> Data {
        Data(("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100\" height=\"100\">" + hrefs.map { "<image href=\"\($0)\" width=\"9\" height=\"9\"/>" }.joined() + "</svg>").utf8)
    }

    /// The pictures of a document after the check.
    private func pictures(in document: Data) -> [SourcePicture] {
        String(decoding: document, as: UTF8.self).components(separatedBy: ";base64,").dropFirst().compactMap { part in
            Data(base64Encoded: String(part.prefix { $0.isLetter || $0.isNumber || "+/=".contains($0) })).flatMap { try? SourcePicture.read($0) }
        }
    }

    func testDocumentsWithOrdinaryPicturesStayAsTheyAre() throws {
        let document = svg([Self.url(try Self.picture(300, 200)), "https://example.com/a.png", "data:,", "data:font/woff2;base64,AAAA"])
        var check = EmbeddedPictures(bytes: Limits.pictureMaxBytes)
        XCTAssertEqual(check.limitSVG(document), document)
        XCTAssertEqual(check.omitted + check.reduced, 0)
        XCTAssertEqual(check.bytes, Limits.pictureMaxBytes - 300 * 200 * 4)
    }

    func testTooLargePictureBecomesGrey() throws {
        for href in [Self.url(Self.png(30_000, 15_000, animated: true)), " data:;base64,\n" + Self.png(30_000, 15_000).base64EncodedString(options: .lineLength76Characters)] {
            var check = EmbeddedPictures(bytes: Limits.pictureMaxBytes)
            let out = try XCTUnwrap(check.limitSVG(svg([href, Self.url(try Self.picture(30, 20))])))
            XCTAssertEqual(check.omitted, 1)
            XCTAssertEqual(pictures(in: out).map(\.width), [64, 30])
            XCTAssertEqual(pictures(in: out).first?.height, 32)
            XCTAssertTrue(XMLParser(data: out).parse())
        }
    }

    func testPicturesShareOneBudget() throws {
        let one = Self.url(try Self.picture(100, 100))
        var check = EmbeddedPictures(bytes: 100 * 100 * 4 * 2)
        let out = try XCTUnwrap(check.limitSVG(svg([one, one, one])))
        XCTAssertEqual(pictures(in: out).map(\.width), [100, 100, 64])
        XCTAssertEqual(check.omitted, 1)
        XCTAssertEqual(check.bytes, 0)
    }

    func testLargePhotoIsReducedInsteadOfLeftOut() throws {
        let photo = Self.url(try Self.picture(3000, 1500, type: "public.jpeg"), "image/jpeg")
        var check = EmbeddedPictures(bytes: 1_000_000, reductions: 1)
        let out = try XCTUnwrap(check.limitSVG(svg([photo, photo])))
        XCTAssertEqual(pictures(in: out).map(\.width), [2048, 64])
        XCTAssertEqual([check.reduced, check.omitted], [1, 1])
        let clear = Self.url(try Self.picture(3000, 1500, alpha: true))
        var again = EmbeddedPictures(bytes: 1_000_000)
        XCTAssertEqual(again.limitHTML("<img src=\"\(clear)\">").hasPrefix("<img src=\"data:image/png;base64,"), true, "transparency is kept")
    }

    func testPictureInsideAnSVGInsideAnSVG() throws {
        let inner = svg([Self.url(Self.png(24_000, 24_000, animated: true))])
        let plain = "data:image/svg+xml," + String(decoding: inner, as: UTF8.self).addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        for href in [Self.url(inner, "image/svg+xml"), plain] {
            var check = EmbeddedPictures(bytes: Limits.pictureMaxBytes)
            let out = try XCTUnwrap(check.limitSVG(svg([href])))
            XCTAssertEqual(check.omitted, 1)
            XCTAssertNotEqual(out, svg([href]))
        }
    }

    func testSVGWithEntities() throws {
        let start = "<!DOCTYPE svg [<!ENTITY start \"data:image/png;base64,\"><!ENTITY ns \"http://www.w3.org/2000/svg\">]><svg xmlns=\"&ns;\"><image href=\"&start;"
        func document(_ picture: Data) -> Data { Data((start + picture.base64EncodedString() + "\"/></svg>").utf8) }
        var check = EmbeddedPictures(bytes: Limits.pictureMaxBytes)
        let small = document(try Self.picture(30, 20))
        XCTAssertEqual(check.limitSVG(small), small)
        XCTAssertEqual(check.bytes, Limits.pictureMaxBytes - 30 * 20 * 4)
        XCTAssertNil(check.limitSVG(document(Self.png(24_000, 24_000))))
        XCTAssertNil(check.limitSVG(svg(["&#100;ata:image/png;base64," + Self.png(24_000, 24_000).base64EncodedString()])))
    }

    func testStyleSheetsAndEscapedAttributes() {
        let large = Self.url(Self.png(24_000, 24_000))
        for html in ["<style>a{background:url(\(large))}</style>", "<style>a{background:url('\(large)')}</style>",
                     "<p style=\"background:url(&quot;\(large)&quot;)\">x</p>", "<img src=\"\(large)\" alt=\"\">", "<img src=\(large)>"] {
            var check = EmbeddedPictures(bytes: Limits.pagePictureBytes)
            let out = check.limitHTML(html)
            XCTAssertEqual(check.omitted, 1, html.prefix(40).description)
            let around = html.components(separatedBy: large)
            XCTAssertTrue(out.hasPrefix(around[0] + "data:image/png;base64,") && out.hasSuffix(around[1]), "the rest stays")
            XCTAssertEqual(pictures(in: Data(out.utf8)).map(\.width), [64])
        }
    }

    func testBase64WithoutPadding() {
        let bytes = Data([1, 2, 3, 4, 5])
        func decoded(_ s: String) -> Data { Data(s.utf8).withUnsafeBytes { EmbeddedPictures.content($0[0..<s.utf8.count], base64: true) } }
        XCTAssertEqual(decoded("AQIDBAU="), bytes)
        XCTAssertEqual(decoded("AQID\n BAU"), bytes)
        XCTAssertEqual(decoded("AQID&#10;BAU%3D"), bytes)
        XCTAssertEqual(decoded("AQIDBA"), bytes.prefix(4))
    }

    // MARK: Pictures inside a PDF page

    private func pdf(width: Int, height: Int, bits: Int = 8, filter: String = "/FlateDecode", inForm: Bool = false) throws -> CGPDFPage {
        let picture = "<</Type/XObject/Subtype/Image/Width \(width)/Height \(height)/ColorSpace/DeviceGray/BitsPerComponent \(bits)/Filter\(filter)/Length 0>>stream\n\nendstream"
        let form = "<</Type/XObject/Subtype/Form/BBox[0 0 9 9]/Resources<</XObject<</P 5 0 R>>>>/Length 0>>stream\n\nendstream"
        let objects = ["<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Kids[3 0 R]/Count 1/Resources<</XObject<</X \(inForm ? 4 : 5) 0 R>>>>>>",
                       "<</Type/Page/Parent 2 0 R/MediaBox[0 0 9 9]>>", form, picture]
        var text = "%PDF-1.4\n", offsets: [Int] = []
        for (i, object) in objects.enumerated() {
            offsets.append(text.utf8.count)
            text += "\(i + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = text.utf8.count
        text += "xref\n0 6\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        text += "trailer\n<</Size 6/Root 1 0 R>>\nstartxref\n\(start)\n%%EOF"
        let provider = try XCTUnwrap(CGDataProvider(data: Data(text.utf8) as CFData))
        return try XCTUnwrap(CGPDFDocument(provider)?.page(at: 1))
    }

    func testPDFPageWithALargePicture() throws {
        XCTAssertTrue(PDFPictures.fit(try pdf(width: 15_000, height: 10_000)))
        XCTAssertFalse(PDFPictures.fit(try pdf(width: 15_001, height: 10_000)))
        XCTAssertFalse(PDFPictures.fit(try pdf(width: 15_001, height: 10_000, inForm: true)))
        XCTAssertFalse(PDFPictures.fit(try pdf(width: 15_001, height: 10_000, filter: "[/ASCII85Decode/FlateDecode]")))
        XCTAssertTrue(PDFPictures.fit(try pdf(width: 15_001, height: 10_000, filter: "/DCTDecode")))
        XCTAssertTrue(PDFPictures.fit(try pdf(width: 15_001, height: 10_000, filter: "[/ASCII85Decode/DCTDecode]")))
        XCTAssertTrue(PDFPictures.fit(try pdf(width: 15_001, height: 10_000, bits: 1)), "1-bit scan")
    }
}
