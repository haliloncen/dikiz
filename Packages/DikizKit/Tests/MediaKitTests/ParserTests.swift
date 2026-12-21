import AppKit
import COpenEXR
import CoreText
import RenderKit
import XCTest
@testable import MediaKit

final class ParserTests: XCTestCase {
    override func setUp() { L10n.forcedLanguage = "en" }
    override func tearDown() { L10n.forcedLanguage = nil }

    func data(_ name: String) throws -> Data { try Data(contentsOf: fixture(name)) }

    // MARK: detection

    func testKindDetectionByNameAndByContent() throws {
        for (name, kind) in mediaFixtures {
            let head = [UInt8](try data(name).prefix(4096))
            XCTAssertEqual(MediaKind.detect(url: fixture(name), contentType: nil, head: head), kind, name)
        }
        // Strong magic wins over a wrong extension; text formats keep the extension.
        for name in ["images/sample.qoi", "fonts/sample.woff2", "midi/sample.mid", "audio/sample.flac", "audio/sample.ogg", "matroska/sample.webm"] {
            let head = [UInt8](try data(name).prefix(4096))
            let expected = mediaFixtures.first { $0.0 == name }!.1
            XCTAssertEqual(MediaKind.detect(url: URL(fileURLWithPath: "/tmp/renamed.bin"), contentType: nil, head: head), expected, name)
        }
    }

    // MARK: subtitles

    func testSubtitleDumpsMatchGolden() throws {
        for name in ["sample.srt", "sample.vtt", "sample.ass", "sample.ssa", "sample.sbv", "cp1254.srt"] {
            let loaded = try SubtitleRender.load(fixture("subs/" + name))
            XCTAssertNil(Golden.checkText(loaded.doc.dump(), golden: golden("subs/\(name).txt")), name)
        }
    }

    func testSubtitleDetails() throws {
        let srt = try SubtitleRender.load(fixture("subs/sample.srt")).doc
        XCTAssertEqual(srt.cues.count, 3)
        XCTAssertEqual(srt.cues[0].start, 1.0, accuracy: 1e-6)
        XCTAssertEqual(srt.cues[0].text, "Merhaba, dünya!\nİkinci satır.")
        XCTAssertEqual(srt.cues[1].text, "Kırmızı & mavi")
        XCTAssertEqual(srt.cues[2].start, 3600, accuracy: 1e-6)
        let vtt = try SubtitleRender.load(fixture("subs/sample.vtt")).doc
        XCTAssertEqual(vtt.cues.map(\.text), ["Selam Ali", "İki\nsatır"])
        XCTAssertEqual(vtt.cues[0].speaker, "Ayşe")
        let ass = try SubtitleRender.load(fixture("subs/sample.ass")).doc
        XCTAssertEqual(ass.cues.count, 2)
        XCTAssertEqual(ass.cues.first { $0.speaker == "Mehmet" }?.text, "Merhaba, nasılsın?\nYeni satır")
        XCTAssertTrue(ass.cues.contains { $0.text == "Tabela, virgüllü, metin" })
        // Windows-1254 bytes are decoded as Turkish.
        let legacy = try SubtitleRender.load(fixture("subs/cp1254.srt"))
        XCTAssertEqual(legacy.doc.cues.first?.text, "Şişli'de ığdır çığlığı")
    }

    func testSubtitleTimes() {
        XCTAssertEqual(SubtitleParser.time("00:00:01,500"), 1.5)
        XCTAssertEqual(SubtitleParser.time("01:02.250"), 62.25)
        XCTAssertEqual(SubtitleParser.time("1:00:00.00"), 3600)
        XCTAssertNil(SubtitleParser.time("abc"))
        XCTAssertNil(SubtitleParser.time("00:99:99"))
        XCTAssertEqual(Fmt.timestamp(3661.5), "01:01:01.500")
        XCTAssertEqual([Fmt.bytes(1), Fmt.bytes(999), Fmt.bytes(12_345), Fmt.bytes(1_250_000), Fmt.bytes(250_000_000)],
                       ["1 byte", "999 bytes", "12 KB", "1.2 MB", "250 MB"])
        L10n.forcedLanguage = "tr"
        XCTAssertEqual([Fmt.bytes(999), Fmt.bytes(1_250_000)], ["999 bayt", "1,2 MB"])
    }

    // MARK: images (compared with Pillow / ImageMagick output)

    func referencePixels(_ name: String) throws -> RGBAImage {
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try data("images/ref/\(name).png")))
        var img = try RGBAImage(width: rep.pixelsWide, height: rep.pixelsHigh)
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                var px = [Int](repeating: 0, count: 4)
                rep.getPixel(&px, atX: x, y: y)
                switch rep.samplesPerPixel {
                case 4: img.set(x, y, UInt8(px[0]), UInt8(px[1]), UInt8(px[2]), UInt8(px[3]))
                case 3: img.set(x, y, UInt8(px[0]), UInt8(px[1]), UInt8(px[2]), 255)
                case 2: img.set(x, y, UInt8(px[0]), UInt8(px[0]), UInt8(px[0]), UInt8(px[1]))
                default: img.set(x, y, UInt8(px[0]), UInt8(px[0]), UInt8(px[0]), 255)
                }
            }
        }
        return img
    }

    func assertSamePixels(_ a: RGBAImage, _ b: RGBAImage, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.width, b.width, name, file: file, line: line)
        XCTAssertEqual(a.height, b.height, name, file: file, line: line)
        guard a.width == b.width, a.height == b.height else { return }
        var bad = 0
        for i in stride(from: 0, to: a.pixels.count, by: 4) {
            if a.pixels[i + 3] == 0 && b.pixels[i + 3] == 0 { continue }
            if a.pixels[i..<(i + 4)] != b.pixels[i..<(i + 4)] { bad += 1 }
        }
        XCTAssertEqual(bad, 0, "\(name): \(bad) pixels differ", file: file, line: line)
    }

    func testRasterDecodersMatchReferenceDecoders() throws {
        assertSamePixels(try QOIDecoder.decode([UInt8](try data("images/sample.qoi"))), try referencePixels("sample.qoi"), "qoi")
        for n in ["sample8.pcx", "sample24.pcx", "mono.pcx"] {
            assertSamePixels(try PCXDecoder.decode([UInt8](try data("images/" + n))), try referencePixels(n), n)
        }
        assertSamePixels(try XBMDecoder.decode([UInt8](try data("images/sample.xbm"))), try referencePixels("sample.xbm"), "xbm")
        assertSamePixels(try XPMDecoder.decode([UInt8](try data("images/sample.xpm"))), try referencePixels("sample.xpm"), "xpm")
        assertSamePixels(try WBMPDecoder.decode([UInt8](try data("images/sample.wbmp"))), try referencePixels("sample.wbmp"), "wbmp")
    }

    func testImageIOFormats() throws {
        let apng = try NicheImages.decode(kind: .apng, url: fixture("images/sample.apng"))
        XCTAssertEqual(apng.image.width, 24)
        XCTAssertEqual(apng.frames, 3)
        let psb = try NicheImages.decode(kind: .psb, url: fixture("images/sample.psb"))
        XCTAssertEqual([psb.image.width, psb.image.height], [40, 30])
    }

    func testXPMColorSpecs() {
        XCTAssertEqual(XPMDecoder.color(fromSpec: "c #FF8000").0, 255)
        XCTAssertEqual(XPMDecoder.color(fromSpec: "m white c None").3, 0)
        let grey = XPMDecoder.parse("gray50")
        XCTAssertEqual(Int(grey.0), 127, accuracy: 1)
        XCTAssertEqual(XPMDecoder.parse("#FFFF00000000").0, 255)
    }

    // MARK: EPS

    func testEPSPreviewsAndComments() throws {
        let dos = try EPSFile.read(url: fixture("eps/dos_tiff.eps"))
        XCTAssertTrue(dos.isDOSBinary)
        XCTAssertEqual(dos.previewSource, .tiff)
        XCTAssertEqual([dos.preview?.width, dos.preview?.height], [32, 24])
        XCTAssertEqual(dos.boundingBox?.2, 64.5) // HiRes wins
        XCTAssertEqual(dos.dsc.first { $0.0 == "Title" }?.1, "Dikiz EPS")
        let epsi = try EPSFile.read(url: fixture("eps/epsi.epsi"))
        XCTAssertEqual(epsi.previewSource, .epsi)
        let p = try XCTUnwrap(epsi.preview)
        XCTAssertEqual([p.width, p.height], [16, 8])
        let rep = NSBitmapImageRep(cgImage: p)
        XCTAssertLessThan(rep.colorAt(x: 1, y: 1)!.usingColorSpace(.deviceRGB)!.redComponent, 0.1)   // bar: 1 = black
        XCTAssertGreaterThan(rep.colorAt(x: 10, y: 1)!.usingColorSpace(.deviceRGB)!.redComponent, 0.9)
        let ps = try EPSFile.read(url: fixture("eps/photoshop.eps"))
        XCTAssertEqual(ps.previewSource, .photoshop)
        XCTAssertEqual([ps.preview?.width, ps.preview?.height], [20, 15])
        let plain = try EPSFile.read(url: fixture("eps/plain.ps"))
        XCTAssertNil(plain.preview)
        XCTAssertTrue(plain.postScriptHead.contains("findfont"))
        XCTAssertThrowsError(try EPSFile.parse(head: Data("hello".utf8)) { _, _ in nil })
    }

    // MARK: fonts

    func testWebFontsParseAndLoadInCoreText() throws {
        for (name, format) in [("sample.woff", "WOFF"), ("sample.woff2", "WOFF2")] {
            let f = try WebFont.parse(try data("fonts/" + name))
            XCTAssertEqual(f.format, format)
            XCTAssertEqual(f.names[1], "Dikiz Test Sans", name)
            XCTAssertEqual(f.names[6], "DikizTestSans-Regular", name)
            XCTAssertGreaterThanOrEqual(f.tables.count, 9, name)
            let loaded = try FontRender.load(fixture("fonts/" + name))
            XCTAssertEqual(CTFontCopyPostScriptName(loaded.fonts[0]) as String, "DikizTestSans-Regular")
            XCTAssertEqual(CTFontGetGlyphCount(loaded.fonts[0]), 8)
        }
        XCTAssertThrowsError(try WebFont.parse(Data("OTTOxxxxxxxx".utf8)))
    }

    /// Rounded Mplus (tall ascent/descent): the digit line overlapped the first info row.
    @MainActor
    func testFontSpecimenHeightCoversEveryLine() throws {
        let tall = CTFontCreateWithName("Zapfino" as CFString, 48, nil)
        for font in [try FontRender.load(fixture("fonts/sample.woff2")).fonts[0], tall] {
            let view = FontSpecimenView(font: font)
            let layout = view.layout
            XCTAssertEqual(layout.baselines.count, view.sizes.count)
            let last = CTFontCreateCopyWithAttributes(font, view.sizes[view.sizes.count - 1], nil, nil)
            XCTAssertGreaterThanOrEqual(view.preferredHeight, layout.baselines[layout.baselines.count - 1] + CTFontGetDescent(last))
            XCTAssertEqual(layout.baselines, layout.baselines.sorted())
        }
    }

    // MARK: audio

    func testXiphMetadataGoldens() throws {
        for name in ["sample.flac", "nocover.flac", "sample.ogg", "sample.opus"] {
            let m = try XiphMetadata.read(url: fixture("audio/" + name))
            XCTAssertNil(Golden.checkText(m.dump(), golden: golden("audio/\(name).txt")), name)
            XCTAssertEqual(m.tag("TITLE"), "Dikiz Sınaması", name)
            XCTAssertEqual(m.duration ?? 0, 0.5, accuracy: 0.03, name)
            let cover = m.cover.flatMap { NSBitmapImageRep(data: $0.data) }
            XCTAssertEqual(cover?.pixelsWide, name == "nocover.flac" ? nil : 16, name)
        }
    }

    func testWaveformPeaks() {
        let peaks = Waveform.peaks(url: fixture("audio/sample.flac"), bins: 50, duration: 0.5, maxSeconds: 5)
        XCTAssertNotNil(peaks)
        XCTAssertTrue((peaks ?? []).contains { $0 > 0.05 })
    }

    // MARK: MIDI

    func testMIDI() throws {
        let m = try MIDIFile.parse(try data("midi/sample.mid"))
        XCTAssertNil(Golden.checkText(m.dump(), golden: golden("midi/sample.mid.txt")))
        XCTAssertEqual(m.tracks.count, 3)
        XCTAssertEqual(m.notes.count, 8)
        XCTAssertEqual(m.bpm ?? 0, 120, accuracy: 0.01)
        // 960 ticks at 120 bpm (1 s) + 240 ticks... the bass "never off" note ends at track end.
        XCTAssertEqual(m.duration, 2.25, accuracy: 0.001)
        XCTAssertEqual(m.timeSignature, "3/4")
        XCTAssertEqual(m.keySignature, "D minor")
        let riff = try MIDIFile.parse(try data("midi/sample.rmi"))
        XCTAssertEqual(riff.notes, m.notes)
        XCTAssertThrowsError(try MIDIFile.parse(Data("MThd".utf8)))
    }

    // MARK: Matroska

    func testMatroska() throws {
        let webm = try MatroskaInfo.read(url: fixture("matroska/sample.webm"))
        XCTAssertEqual(webm.docType, "webm")
        XCTAssertEqual(webm.tracks.map(\.codec), ["V_VP9", "A_OPUS"])
        XCTAssertEqual([webm.tracks[0].width, webm.tracks[0].height], [64, 48])
        XCTAssertEqual(webm.duration ?? 0, 0.5, accuracy: 0.05)
        XCTAssertEqual(webm.title, "Dikiz WebM")
        let mka = try MatroskaInfo.read(url: fixture("matroska/sample.mka"))
        XCTAssertFalse(mka.hasVideo)
        XCTAssertEqual(mka.attachments.first?.mime, "image/png")
        XCTAssertEqual(mka.cover.flatMap { $0.data }.flatMap { NSBitmapImageRep(data: $0) }?.pixelsWide, 16)
        XCTAssertTrue(mka.tags.contains { $0 == ("ARTIST", "Synthetic") })
        XCTAssertThrowsError(try MatroskaInfo.parse(head: [0x1A, 0x45, 0xDF, 0xA3, 0x80], fileSize: 5, includeAttachmentData: false) { _, _ in nil })
    }

    // MARK: EXR (fixtures written here with the COpenEXR writer)

    func ramp(_ p: Int, _ c: String, _ x: Int, _ y: Int) -> Float {
        let v: Float = c.hasSuffix("R") ? Float(x) / 31 : c.hasSuffix("G") ? Float(y) / 15 : c.hasSuffix("A") ? 1 : 0.5
        return p == 0 ? v : v * 0.25
    }

    func testEXRCompressionsRoundTrip() throws {
        let compressions: [(exr_compression_t, Float)] = [
            (EXR_COMPRESSION_NONE, 0.001), (EXR_COMPRESSION_RLE, 0.001), (EXR_COMPRESSION_ZIPS, 0.001), (EXR_COMPRESSION_ZIP, 0.001),
            (EXR_COMPRESSION_PIZ, 0.001), (EXR_COMPRESSION_PXR24, 0.001), (EXR_COMPRESSION_B44, 0.03), (EXR_COMPRESSION_B44A, 0.03),
            (EXR_COMPRESSION_DWAA, 0.05), (EXR_COMPRESSION_DWAB, 0.05),
        ]
        for (c, tolerance) in compressions {
            let url = try exrFile(width: 32, height: 16, compression: c, channels: ["R", "G", "B", "A"], pixel: ramp)
            let f = try EXRFile(url: url)
            let part = try XCTUnwrap(f.parts.first)
            XCTAssertEqual(part.compression, String(cString: dikiz_exr_compression_name(c)))
            XCTAssertEqual(part.layers.count, 1)
            let img = try f.decode(part: 0, layer: part.layers[0], maxSide: 64, seconds: 5)
            XCTAssertEqual([img.width, img.height], [32, 16])
            var worst: Float = 0
            for y in 0..<16 { for x in 0..<32 {
                let o = (y * 32 + x) * 4
                worst = max(worst, abs(img.rgba[o] - Float(x) / 31), abs(img.rgba[o + 1] - Float(y) / 15), abs(img.rgba[o + 2] - 0.5))
            } }
            XCTAssertLessThanOrEqual(worst, tolerance, part.compression)
        }
    }

    func testEXRLayersPartsAndSampling() throws {
        let url = try exrFile(width: 64, height: 32, compression: EXR_COMPRESSION_ZIP,
                              channels: ["Z", "diffuse.B", "diffuse.G", "diffuse.R"]) { _, c, x, _ in c == "Z" ? Float(x) : 0.25 }
        let f = try EXRFile(url: url)
        let layers = f.parts[0].layers
        XCTAssertEqual(Set(layers.map(\.name)), ["diffuse", "Z"])
        XCTAssertEqual(layers.first?.name, "diffuse")
        let z = try XCTUnwrap(layers.first { $0.name == "Z" })
        let small = try f.decode(part: 0, layer: z, maxSide: 16, seconds: 5)
        XCTAssertEqual([small.width, small.height], [16, 8])
        XCTAssertEqual(small.rgba[0], small.rgba[1]) // single channels are shown as grey
        let two = try exrFile(width: 8, height: 8, compression: EXR_COMPRESSION_PIZ, parts: ["beauty", "mask"], channels: ["R", "G", "B"], pixel: ramp)
        let g = try EXRFile(url: two)
        XCTAssertEqual(g.parts.map(\.name), ["beauty", "mask"])
        let mask = try g.decode(part: 1, layer: g.parts[1].layers[0], maxSide: 8, seconds: 5)
        XCTAssertEqual(mask.rgba[(7 * 8 + 7) * 4 + 1], (7.0 / 15) * 0.25, accuracy: 0.002)
    }

    func testEXRToneMapAndExposure() throws {
        let url = try exrFile(width: 4, height: 1, compression: EXR_COMPRESSION_NONE, half: false, channels: ["R", "G", "B"]) { _, _, x, _ in [0, 0.25, 0.5, 8][x] }
        let f = try EXRFile(url: url)
        let img = try f.decode(part: 0, layer: f.parts[0].layers[0], maxSide: 4, seconds: 5)
        func value(_ ev: Float, _ x: Int) throws -> CGFloat {
            let cg = try XCTUnwrap(EXRToneMap.image(img, exposure: ev))
            var px = [Int](repeating: 0, count: 4)
            NSBitmapImageRep(cgImage: cg).getPixel(&px, atX: x, y: 0) // raw sRGB value (colorAt goes through calibrated RGB)
            return CGFloat(px[0]) / 255
        }
        XCTAssertEqual(try value(0, 1), 0.537, accuracy: 0.01) // sRGB(0.25)
        XCTAssertEqual(try value(1, 1), try value(0, 2), accuracy: 0.01)
        XCTAssertEqual(try value(0, 3), 1, accuracy: 0.001)
        XCTAssertLessThan(EXRToneMap.autoExposure(img), 0) // bright pixel pulls exposure down
        XCTAssertThrowsError(try EXRFile(url: fixture("images/sample.qoi")))
    }
}
