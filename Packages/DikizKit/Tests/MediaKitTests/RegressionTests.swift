import AppKit
import COpenEXR
import Core
import Network
import RenderKit
import WebKit
import XCTest
@testable import MediaKit

/// One test per defect found in review: inputs that used to crash, hang, leak or show too much.
final class RegressionTests: XCTestCase {
    override func setUp() { L10n.forcedLanguage = "en" }
    override func tearDown() { L10n.forcedLanguage = nil }

    func be32(_ v: UInt32) -> [UInt8] { withUnsafeBytes(of: v.bigEndian) { Array($0) } }
    let allOnes = [UInt8](repeating: 0xFF, count: 8)

    @MainActor
    func descendants(_ v: NSView) -> [NSView] { v.subviews.flatMap { [$0] + descendants($0) } }

    @MainActor
    func texts(_ v: NSView) -> String {
        descendants(v).compactMap { ($0 as? NSTextField)?.stringValue ?? ($0 as? NSTextView)?.string }.joined(separator: "\n")
    }

    /// Preview and thumbnail of a file, both drawn.
    @MainActor
    @discardableResult
    func renderBoth(_ url: URL) async throws -> (preview: NSView, thumbnail: Data?) {
        let thumb = try MediaThumbnails.drawing(for: thumbnailInput(url)).flatMap { png($0) }
        let view = try await MediaPreview.makeView(for: previewInput(url))
        XCTAssertNotNil(Offscreen.png(of: view))
        return (view, thumb)
    }

    func seconds(_ body: () throws -> Void) rethrows -> Double {
        let t0 = DispatchTime.now()
        try body()
        return Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e9
    }

    // MARK: line ends

    /// LF, CRLF and CR files give the same result in every text format.
    func testLineEndsDoNotChangeTheResult() throws {
        for name in textFixtures {
            let kind = try XCTUnwrap(mediaFixtures.first { $0.0 == name }?.1)
            let original = try Data(contentsOf: fixture(name))
            var results: [String] = []
            for end in LineEnd.allCases {
                let data = end.applied(to: original)
                let url = try tempFile(data, ext: fixture(name).pathExtension)
                switch kind {
                case .subtitles: results.append(try SubtitleRender.load(url).doc.dump())
                case .eps:
                    let f = try EPSFile.read(url: url)
                    let pixels = f.preview.flatMap { ImageIOHelper.png($0) }?.base64EncodedString() ?? "-"
                    results.append("\(f.previewSource?.rawValue ?? "-") \(String(describing: f.boundingBox)) \(f.dsc) \(f.postScriptHead) \(pixels)")
                default:
                    results.append(try XCTUnwrap(ImageIOHelper.png(try NicheImages.decode(kind: kind, data: data).image)).base64EncodedString())
                }
            }
            XCTAssertEqual(results[0], results[1], "\(name) CRLF")
            XCTAssertEqual(results[0], results[2], "\(name) CR")
        }
    }

    // MARK: PostScript

    func testEPSIPreviewWithOddRanges() throws {
        for text in ["%!PS\n%%BeginPreview: 8 1 1 %%EndPreview\n%%EOF", "%!PS\n%%BeginPreview: 8 1 1 1", "%!PS\r\n%%BeginPreview:", "%!PS\n%%EndPreview\n%%BeginPreview: 8 1 1 1\n% F0\n",
                     "%!PS\n%%BeginPreview: 9223372036854775807 9223372036854775807 8 1\n% F0\n"] {
            _ = try EPSFile.parse(head: Data(text.utf8)) { _, _ in nil }
        }
    }

    /// The JPEG thumbnail inside an XMP packet (Illustrator EPS files without a TIFF preview).
    @MainActor
    func testXMPThumbnail() async throws {
        let ps = try EPSFile.read(url: fixture("eps/photoshop.eps"))
        let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(ps.preview))
        let jpeg = try XCTUnwrap(rep.representation(using: .jpeg, properties: [:]))
        let base64 = jpeg.base64EncodedString(options: .lineLength76Characters).replacingOccurrences(of: "\r\n", with: "&#xA;")
        for end in LineEnd.allCases {
            let text = """
            %!PS-Adobe-3.1 EPSF-3.0
            %%Creator: Adobe Illustrator(R) (synthetic)
            %%Title: logo.eps
            %%BoundingBox: 0 0 20 15
            %%EndComments
            %begin_xml_packet: 1000
            <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?><x:xmpmeta xmlns:x="adobe:ns:meta/"><xmpGImg:format>JPEG</xmpGImg:format>
            <xmpGImg:image>\(base64)</xmpGImg:image></x:xmpmeta><?xpacket end="w"?>
            %end_xml_packet
            %%EOF
            """
            let url = try tempFile(end.applied(to: Data(text.utf8)), ext: "eps")
            let file = try EPSFile.read(url: url)
            XCTAssertEqual(file.previewSource, .xmp)
            XCTAssertEqual([file.preview?.width, file.preview?.height], [20, 15])
            let (view, thumb) = try await renderBoth(url)
            XCTAssertNotNil(thumb)
            XCTAssertTrue(texts(view).contains("Embedded XMP preview"))
        }
        XCTAssertNil(EPSFile.xmpThumbnail(Array("<xmpGImg:image>&&&&".utf8)))
        XCTAssertNil(EPSFile.xmpThumbnail(Array("</xmpGImg:image><xmpGImg:image>AAAA&#xA</xmpGImg:image>".utf8)))
    }

    /// A key in a PostScript file must not reach any row, whatever the line ends and wherever it is.
    @MainActor
    func testNoKeyTextFromPostScriptOnScreen() async throws {
        let marker = "-----BEGIN RSA " + "PRIVATE KEY-----"
        let key = "MIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678" // invented, as long as a real line
        let bodies = [
            ["%!PS-Adobe-3.0", "%%Title: (x)", "%%EndComments", "% \(marker)", "% \(key)", "showpage", ""],
            ["%!PS-Adobe-3.0 \(marker) \(key)", "%%EndComments"],
            ["%!PS-Adobe-3.0", "%%Title: \(marker) \(key)", "%%EndComments"],
            // Behind a long first line, and behind the first 16 KB.
            ["%!PS-Adobe-3.0", "% " + String(repeating: "a", count: 20_000) + marker, "% \(key)"],
        ]
        for body in bodies {
            for end in LineEnd.allCases {
                let view = try await MediaPreview.makeView(for: previewInput(try tempFile(Data(body.joined(separator: end.rawValue).utf8), ext: "ps")))
                XCTAssertFalse(texts(view).contains("MIIfakefake"))
                XCTAssertFalse(texts(view).contains("PRIVATE KEY"))
            }
        }
        // An ordinary file keeps its rows, and the header row stays short.
        let long = "%!PS-Adobe-3.0 " + String(repeating: "x", count: 5000) + "\r\n%%Title: (ok)\r\n"
        let view = try await MediaPreview.makeView(for: previewInput(try tempFile(Data(long.utf8), ext: "ps")))
        XCTAssertTrue(texts(view).contains("ok"))
        XCTAssertLessThanOrEqual(try EPSFile.parse(head: Data(long.utf8)) { _, _ in nil }.dsc.map(\.1.count).max() ?? 0, 200)
    }

    /// Review 2026-12-19 (build 5): the "first lines" thumbnail and the preview's rows and excerpt drew
    /// tokens and URL passwords of a PostScript file; only key material was hidden. The thumbnail of
    /// such a file draws exactly what a file holding the masked text draws.
    @MainActor
    func testTokensInPostScriptAreMaskedInPreviewAndThumbnail() async throws {
        let token = "ghp_" + "FAKEpsToken0123456789abcdefABCDEF"
        let body = ["%!PS-Adobe-3.0", "%%Title: (report)", "%%For: https://ci:FAKEpsPass0001@build.example.invalid", "%%EndComments",
                    "% api_token = \(token)", "/Helvetica findfont 12 scalefont setfont", "72 720 moveto (Hello) show", "showpage", ""]
        let url = try tempFile(Data(body.joined(separator: "\n").utf8), ext: "ps")
        let file = try EPSFile.read(url: url)
        let shown = file.postScriptHead + "\n" + file.dsc.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
        for secret in ["FAKEpsPass0001", "FAKEpsToken"] { XCTAssertFalse(shown.contains(secret), "\(secret) in\n\(shown)") }
        XCTAssertTrue(file.postScriptHead.contains("build.example.invalid") && file.postScriptHead.contains("(Hello) show"), file.postScriptHead)
        XCTAssertTrue(file.dsc.contains { $0.1.contains("build.example.invalid") }, "\(file.dsc)")

        let (view, thumb) = try await renderBoth(url)
        for secret in ["FAKEpsPass0001", "FAKEpsToken"] { XCTAssertFalse(texts(view).contains(secret), secret) }
        let drawn = try XCTUnwrap(thumb)
        let reference = try XCTUnwrap(try MediaThumbnails.drawing(for: thumbnailInput(try tempFile(Data(file.postScriptHead.utf8), ext: "ps"))).flatMap { png($0) })
        XCTAssertEqual(drawn, reference, "the thumbnail draws the masked lines")

        // The section's brand keeps its root upper case in Turkish.
        L10n.forcedLanguage = "tr"
        defer { L10n.forcedLanguage = "en" }
        let turkish = texts(try await MediaPreview.makeView(for: previewInput(url)))
        XCTAssertTrue(turkish.contains("POSTSCRIPT (İLK SATIRLAR)"), turkish)
    }

    // MARK: numbers that do not fit

    func testPCXPlaneNarrowerThanTheImageIsRefused() {
        var b = [UInt8](repeating: 0, count: 128)
        b[0] = 10; b[1] = 5; b[3] = 8
        b[8] = 29; b[10] = 3      // 30 x 4
        b[65] = 3; b[66] = 10     // 3 planes, 10 bytes per line instead of 30
        b += [UInt8](repeating: 7, count: 4096)
        XCTAssertThrowsError(try PCXDecoder.decode(b))
        b[66] = 30
        XCTAssertNoThrow(try PCXDecoder.decode(b))
    }

    func testXPMExtremeNumbers() throws {
        func xpm(_ values: String, _ color: String = "#FF0000") -> Data {
            Data("/* XPM */\r\nstatic char *a[] = {\r\n\"\(values)\",\r\n\"a c \(color)\",\r\n\"a\"\r\n};".utf8)
        }
        XCTAssertNoThrow(try NicheImages.decode(kind: .xpm, data: xpm("1 1 1 1")))
        for values in ["9 9223372036854775807 1 1", "9223372036854775807 1 1 1", "1 -1 1 1", "0 1 1 1", "1 1 9223372036854775807 1", "1 1 1 9223372036854775807", "65536 1 1 1"] {
            XCTAssertThrowsError(try NicheImages.decode(kind: .xpm, data: xpm(values)), values)
        }
        for color in ["#-1-1-1", "#+1+1+1", "#", "#1", "#ÿÿÿ", "gray101", "gray-1"] { // signs used to give a negative component
            XCTAssertNoThrow(try NicheImages.decode(kind: .xpm, data: xpm("1 1 1 1", color)), color)
        }
    }

    func testXBMVariants() throws {
        func pixels(_ text: String) throws -> [UInt8] {
            let img = try XBMDecoder.decode(Array(text.utf8))
            return stride(from: 0, to: img.pixels.count, by: 4).map { img.pixels[$0] == 0 ? 1 : 0 }
        }
        let expected: [UInt8] = [1, 0, 1, 0, 0, 0, 0, 0, 0, 1] + [0, 1, 0, 0, 0, 0, 0, 0, 1, 0]
        XCTAssertEqual(try pixels("#define a_width 10\r\n#define a_height 2\r\nstatic char a_bits[] = {\r\n 0x05, 0x02,\r\n 0X02, 0x01 };"), expected)
        XCTAssertEqual(try pixels("#define a_width 10\n#define a_height 2\nstatic short a_bits[] = { 0x0205, 258 };"), expected) // X10: 16-bit units
        XCTAssertThrowsError(try pixels("#define a_width 10\n#define a_height 2\nstatic char a_bits[] = { 0x05, 0x02, 0x02 };"))
        XCTAssertThrowsError(try pixels("#define a_width 9223372036854775807\n#define a_height 2\nstatic char a_bits[] = { 0x05 };"))
        XCTAssertNoThrow(try pixels("#define a_width 8\n#define a_height 1\nstatic char a_bits[] = { 0xFFFFFFFFFFFFFFFFFFFFFF };"))
    }

    @MainActor
    func testHugeTimesArePrintedOrSkipped() async throws {
        let srt = try tempFile(Data("1\n9999999999999:00:00 --> 9999999999999:00:01\nhello\n\n2\n00:00:01,000 --> 00:00:02,000\nkept\n".utf8), ext: "srt")
        let doc = try SubtitleRender.load(srt).doc
        XCTAssertEqual(doc.cues.map(\.text), ["kept"])
        XCTAssertEqual(doc.skipped, 1)
        try await renderBoth(srt)
        for v in [1e30, -1e30, .infinity, .nan, 9.3e18, Double(Int.max)] {
            XCTAssertEqual(Fmt.timestamp(v), "–")
            XCTAssertEqual(Fmt.duration(v), "–")
        }
        XCTAssertEqual(Fmt.duration(3_600_000), "1000:00:00")
        XCTAssertEqual(Fmt.timestamp(-1.5), "-00:00:01.500")
    }

    func smf(division: [UInt8], _ events: [UInt8]) -> Data {
        Data(Array("MThd".utf8) + [0, 0, 0, 6, 0, 0, 0, 1] + division + Array("MTrk".utf8) + be32(UInt32(events.count)) + events)
    }

    func testMIDISMPTEDivision() throws {
        let note: [UInt8] = [0, 0x90, 60, 90, 100, 0x80, 60, 0, 0, 0xFF, 0x2F, 0]
        for high in UInt8(0x80)...0xFF {
            let m = try MIDIFile.parse(smf(division: [high, 40], note))
            XCTAssertTrue(m.smpte)
            XCTAssertEqual(m.division, (256 - Int(high)) * 40)
            XCTAssertEqual(m.notes.count, 1)
        }
    }

    /// sample.kar printed the raw @K/@L/@T tags and stopped at "\\Twin"; the later syllables were lost.
    func testKaraokeLyricsAndTags() throws {
        func text(_ delta: UInt8, _ type: UInt8, _ s: String) -> [UInt8] { [delta, 0xFF, type, UInt8(s.utf8.count)] + Array(s.utf8) }
        var events = text(0, 1, "@KMIDI KARAOKE FILE") + text(0, 1, "@LENGLISH") + text(0, 1, "@TTwinkle Twinkle") + text(0, 1, "@TTraditional")
        for (i, syllable) in ["\\Twin", "kle ", "twin", "kle ", "/lit", "tle ", "star", "\\How ", "I"].enumerated() {
            events += text(i == 0 ? 0 : 60, 1, syllable)
        }
        events += [0, 0x90, 60, 90, 100, 0x80, 60, 0, 0, 0xFF, 0x2F, 0]
        let m = try MIDIFile.parse(smf(division: [0, 100], events))
        XCTAssertEqual(m.karaokeTags.map { String($0.tag) + $0.text }, ["KMIDI KARAOKE FILE", "LENGLISH", "TTwinkle Twinkle", "TTraditional"])
        XCTAssertEqual(m.lyrics, "Twinkle twinkle\nlittle star\n\nHow I")
        XCTAssertTrue(m.texts.isEmpty, "tags and syllables are not shown as raw text")
        // Lyric meta events (FF 05) of a plain MIDI file join the same way; CR breaks a line.
        let plain = try MIDIFile.parse(smf(division: [0, 100], text(0, 5, "Hel") + text(10, 5, "lo\r") + text(10, 5, "world") + [0, 0xFF, 0x2F, 0]))
        XCTAssertEqual(plain.lyrics, "Hello\nworld")
        XCTAssertEqual(plain.lyricsCount, 3)
        // Both at once (converted .kar files): one source is shown, the lyric events, not "TwinTwinklekle".
        var both = text(0, 1, "@KMIDI KARAOKE FILE")
        for (syllable, lyric) in [("\\Twin", "Twin"), ("kle ", "kle "), ("star", "star")] {
            both += text(10, 1, syllable) + text(0, 5, lyric)
        }
        let twice = try MIDIFile.parse(smf(division: [0, 100], both + [0, 0xFF, 0x2F, 0]))
        XCTAssertEqual(twice.textSyllables, "Twinkle star")
        XCTAssertEqual(twice.lyricEvents, "Twinkle star")
        XCTAssertEqual(twice.lyrics, "Twinkle star")
        let lyricOnly = try MIDIFile.parse(smf(division: [0, 100], text(0, 1, "@KMIDI KARAOKE FILE") + text(0, 1, "\\One ") + text(10, 1, "two")
                                                    + text(0, 5, "Uno ") + text(10, 5, "dos") + [0, 0xFF, 0x2F, 0]))
        XCTAssertEqual(lyricOnly.lyrics, "Uno dos", "the lyric events win when both are present")
    }

    /// First in, first out: two notes on one key end in the order they started.
    func testMIDIOverlappingNotesPairInOrder() throws {
        let m = try MIDIFile.parse(smf(division: [0, 100], [0, 0x90, 60, 90, 100, 60, 80, 100, 60, 0, 100, 60, 0, 0, 60, 70, 0, 0xFF, 0x2F, 0]))
        XCTAssertEqual(m.notes.map(\.velocity), [90, 80, 70])
        XCTAssertEqual(m.notes.map { ($0.end - $0.start) * 2 }, [2, 2, 0.12], accuracy: 1e-9) // 100 ticks = 0.5 s; the last one was never switched off
    }

    // Matroska elements with an 8-byte size field.
    func element(_ id: [UInt8], _ body: [UInt8]) -> [UInt8] {
        id + [0x01, 0, 0, 0] + be32(UInt32(body.count)) + body
    }
    func matroska(_ top: [UInt8]) -> Data {
        Data(element([0x1A, 0x45, 0xDF, 0xA3], element([0x42, 0x82], Array("webm".utf8)) + element([0x42, 0x87], allOnes)) + element([0x18, 0x53, 0x80, 0x67], top))
    }

    @MainActor
    func testMatroskaExtremeNumbers() async throws {
        let video = element([0xE0], [0xB0, 0xBA].flatMap { element([$0], allOnes) } + element([0x54, 0xB0], allOnes) + element([0x54, 0xBA], allOnes))
        let audio = element([0xE1], element([0xB5], be32(Float(1e30).bitPattern)) + element([0x9F], allOnes) + element([0x62, 0x64], allOnes))
        let track = element([0x16, 0x54, 0xAE, 0x6B], element([0xAE], element([0xD7], allOnes) + element([0x83], allOnes) + element([0x23, 0xE3, 0x83], allOnes) + video + audio)
                            + element([0xAE], element([0x83], [1]) + video) + element([0xAE], element([0x83], [2]) + audio))
        let seek = element([0x11, 0x4D, 0x9B, 0x74], element([0x4D, 0xBB], element([0x53, 0xAB], [0x12, 0x54, 0xC3, 0x67]) + element([0x53, 0xAC], allOnes)))
        let durations: [[UInt8]] = [be32(Float(1e30).bitPattern), be32(Float.nan.bitPattern), be32(Float(-5).bitPattern), allOnes]
        for d in durations {
            let info = element([0x15, 0x49, 0xA9, 0x66], element([0x2A, 0xD7, 0xB1], allOnes) + element([0x44, 0x89], d) + element([0x44, 0x61], allOnes))
            let url = try tempFile(matroska(seek + info + track), ext: "webm")
            let parsed = try MatroskaInfo.read(url: url)
            XCTAssertEqual(parsed.tracks.count, 3)
            XCTAssertEqual(parsed.tracks[0].number, Int.max)
            XCTAssertEqual(parsed.tracks[1].width, Int.max)
            let (view, _) = try await renderBoth(url)
            XCTAssertTrue(texts(view).contains("–"))
        }
    }

    func testWaveformWithAnImpossibleLength() {
        for d in [9.2e18, 1e300, .infinity, .nan, -1, 0] {
            XCTAssertNotNil(Waveform.peaks(url: fixture("audio/sample.flac"), bins: 10, duration: d, maxSeconds: 2))
        }
    }

    func testEXRWithNaNAndInfinitePixels() throws {
        let odd: [Float] = [.nan, .infinity, -.infinity, -1, 0, 0.5, 1, 1e30]
        for tile in [0, 4] {
            let url = try exrFile(width: 8, height: 8, compression: EXR_COMPRESSION_NONE, half: false, channels: ["A", "B", "G", "R"], tile: tile) { _, c, x, y in c == "A" ? odd[x] : odd[y] }
            let file = try EXRFile(url: url)
            let img = try file.decode(part: 0, layer: file.parts[0].layers[0], maxSide: 8, seconds: 2)
            for exposure in [Float(0), -8, 8, EXRToneMap.autoExposure(img), EXRRender.stillExposure(img)] {
                XCTAssertNotNil(EXRToneMap.image(img, exposure: exposure))
            }
        }
    }

    // MARK: time

    /// Measured before the fix (Release): 18 s for this file, and minutes for a larger one.
    @MainActor
    func testSubtitleFullOfOpenTagsIsFast() async throws {
        for (what, unit) in [("<", "<"), ("{\\", "{\\"), ("< >", "< \(String(repeating: "x", count: 300))>")] {
            let body = String(repeating: unit, count: 60_000 / unit.utf8.count)
            let small = try tempFile(Data("1\n00:00:01,000 --> 00:00:02,000\n\(body)\n".utf8), ext: "srt")
            let thumb = try seconds { if let d = try MediaThumbnails.drawing(for: thumbnailInput(small)) { _ = png(d) } }
            XCTAssertLessThan(thumb, 0.5, what)
            let big = try tempFile(Data("1\n00:00:01,000 --> 00:00:02,000\n\(String(repeating: body, count: 16))\n".utf8), ext: "srt")
            let t0 = Date()
            let view = try await MediaPreview.makeView(for: previewInput(big))
            XCTAssertNotNil(Offscreen.png(of: view))
            let preview = Date().timeIntervalSince(t0)
            XCTAssertLessThan(preview, 2, what)
            print("PERF tag bomb '\(what)': thumbnail 60 KB \(Int(thumb * 1000)) ms, preview 1 MB \(Int(preview * 1000)) ms")
        }
    }

    /// Measured before the fix (Release): 36 s for 500,000 notes on one key.
    func testMIDIWithManyOpenNotesOnOneKeyIsFast() throws {
        let n = 500_000
        var events: [UInt8] = [0, 0x90, 60, 90]
        for _ in 1..<n { events += [0, 60, 90] }
        for _ in 0..<n { events += [0, 60, 0] }
        events += [1, 0xFF, 0x2F, 0]
        let url = try tempFile(smf(division: [1, 0xE0], events), ext: "mid")
        let thumb = try seconds { if let d = try MediaThumbnails.drawing(for: thumbnailInput(url)) { _ = png(d) } }
        print("PERF 500,000 notes on one key: thumbnail \(Int(thumb * 1000)) ms")
        XCTAssertLessThan(thumb, Limits.thumbnailBudget)
        XCTAssertEqual(try MIDIRender.load(url).notes.count, n)
    }

    func testOggWithJunkAfterTheFirstPageIsFast() throws {
        let start = try Data(contentsOf: fixture("audio/sample.ogg")).prefix(58)
        for fill in [UInt8(ascii: "A"), UInt8(ascii: "O")] {
            let url = try tempFile(start + Data(repeating: fill, count: 20 * 1024 * 1024), ext: "ogg")
            let s = seconds { XCTAssertEqual(try? XiphMetadata.read(url: url).codec, "Vorbis") }
            print("PERF ogg with 20 MB of junk: \(Int(s * 1000)) ms")
            XCTAssertLessThan(s, 1)
        }
        // A damaged page in the middle is still skipped.
        var damaged = [UInt8](try Data(contentsOf: fixture("audio/sample.ogg")))
        damaged.insert(contentsOf: [UInt8](repeating: 0x55, count: 5000), at: 58)
        XCTAssertEqual(try XiphMetadata.parse(head: damaged, tail: Array(damaged.suffix(65_536))).tag("ARTIST"), "Synthetic")
        XCTAssertNoThrow(try XiphMetadata.parse(head: damaged, tail: []))
    }

    // MARK: memory

    /// The extension process lives for days: a closed preview must go away, whether it was ever in a window or not.
    @MainActor
    func testClosedPreviewsAreReleased() async throws {
        var inputs = mediaFixtures.map { ($0.0, fixture($0.0)) }
        inputs.append(("exr", try exrFile(width: 64, height: 64, compression: EXR_COMPRESSION_ZIP, channels: ["B", "G", "R", "n.X", "n.Y", "n.Z"]) { _, _, x, _ in Float(x) / 64 }))
        for (name, url) in inputs {
            for shown in [true, false] {
                weak var released: NSView?
                do {
                    let view = try await MediaPreview.makeView(for: previewInput(url))
                    released = view
                    if shown {
                        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
                        window.isReleasedWhenClosed = false
                        window.contentView?.addSubview(view)
                        view.layoutSubtreeIfNeeded()
                        try await Task.sleep(nanoseconds: 50_000_000)
                        view.removeFromSuperview()
                    }
                }
                let deadline = Date().addingTimeInterval(10)
                while released != nil && Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
                XCTAssertNil(released, "\(name) (\(shown ? "shown" : "never shown")) is still alive after 10 s")
            }
        }
    }

    // MARK: pictures

    /// Runs the run loop (an async test would not let ImageIO's timer fire): the fixture has 3 frames
    /// and plays for 0.45 s, so one pass gives 3 pictures and a looping animation many more.
    @MainActor
    func testAnimatedPNGKeepsLooping() throws {
        let data = try Data(contentsOf: fixture("images/sample.apng"))
        let canvas = ImageCanvasView(image: nil)
        canvas.animate(data: data)
        var changes = 0
        var last: CGImage?
        let end = Date().addingTimeInterval(8)
        while changes < 8 && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            if canvas.image !== last { changes += 1; last = canvas.image }
        }
        XCTAssertGreaterThanOrEqual(changes, 8)
    }

    func testEXRVectorLayers() throws {
        func layers(_ names: [String]) -> [EXRFile.Layer] { EXRFile.layers(of: names.map { .init(name: $0, pixelType: 1, xSampling: 1, ySampling: 1) }) }
        let passes = layers(["VL.Combined.A", "VL.Combined.B", "VL.Combined.G", "VL.Combined.R", "VL.Normal.X", "VL.Normal.Y", "VL.Normal.Z", "VL.Vector.W", "VL.Vector.X", "VL.Vector.Y", "VL.Vector.Z"])
        XCTAssertEqual(passes.map(\.name), ["VL.Combined", "VL.Normal", "VL.Vector", "VL.Vector.W"])
        XCTAssertEqual([passes[1].r, passes[1].g, passes[1].b, passes[1].y], ["VL.Normal.X", "VL.Normal.Y", "VL.Normal.Z", nil])
        // Luminance stays luminance: alone, and next to a depth channel.
        XCTAssertEqual(layers(["Y"]).first?.y, "Y")
        let grey = layers(["Y", "Z"])
        XCTAssertEqual([grey.first?.y, grey.last?.single], ["Y", "Z"])
        // With colour in the same layer X, Y, Z are extra channels.
        XCTAssertEqual(layers(["B", "G", "R", "X", "Y", "Z"]).first?.r, "R")
        XCTAssertEqual(layers(["X", "Y", "Z"]).first?.label, "XYZ")
    }

    func testEXRNormalLayerPixels() throws {
        let url = try exrFile(width: 16, height: 8, compression: EXR_COMPRESSION_ZIP, channels: ["N.X", "N.Y", "N.Z"]) { _, c, _, _ in c == "N.X" ? 0.25 : c == "N.Y" ? 0.5 : 1 }
        let file = try EXRFile(url: url)
        let img = try file.decode(part: 0, layer: file.parts[0].layers[0], maxSide: 16, seconds: 2)
        XCTAssertEqual(Array(img.rgba[0..<4]), [0.25, 0.5, 1, 1])
    }

    /// Scanline and tiled files: complete without a limit, and covered from top to bottom when time runs out.
    func testEXRCutByTimeLimitCoversTheWholePicture() throws {
        let w = 2048, h = 4096
        for tile in [0, 64] {
            let url = try exrFile(width: w, height: h, compression: EXR_COMPRESSION_ZIP, channels: ["B", "G", "R"], tile: tile) { _, c, x, y in
                c == "R" ? 0.5 + Float(y) / Float(h) : 0.5 + Float((x &* 31 ^ y &* 17) & 255) / 2550
            }
            let file = try EXRFile(url: url)
            XCTAssertEqual(file.parts[0].storage, tile > 0 ? "tiled" : "scanline")
            let layer = file.parts[0].layers[0]
            let full = try file.decode(part: 0, layer: layer, maxSide: 512, seconds: 0)
            XCTAssertFalse(full.timedOut)
            for y in [0, 100, 511] { // red is the row, so every row must be in its place
                XCTAssertEqual(full.rgba[y * full.width * 4], 0.5 + (Float(y) + 0.5) / 512, accuracy: 0.003, "tile \(tile) row \(y)")
            }
            let t0 = Date()
            _ = try file.decode(part: 0, layer: layer, maxSide: 512, seconds: 0)
            let cut = try file.decode(part: 0, layer: layer, maxSide: 512, seconds: max(0.002, Date().timeIntervalSince(t0) / 3))
            XCTAssertTrue(cut.timedOut)
            var black = 0
            var worst: Float = 0
            for y in 0..<cut.height {
                let red = cut.rgba[(y * cut.width + 3) * 4]
                if red == 0 { black += 1 } else { worst = max(worst, abs(red - full.rgba[(y * full.width + 3) * 4])) }
            }
            XCTAssertEqual(black, 0, "tile \(tile)")
            XCTAssertLessThan(worst, 0.2, "tile \(tile): rows are filled from nearby rows")
            print("PERF exr \(tile > 0 ? "tiled" : "scanline") cut: \(cut.chunksDecoded) of \(full.chunksDecoded) chunks, worst row error \(worst)")
        }
    }

    /// The tiled writer is a test helper; this checks the tiled reader against the scanline one.
    func testTiledEXRMatchesScanlines() throws {
        func image(_ tile: Int) throws -> EXRFile.FloatImage {
            let url = try exrFile(width: 50, height: 35, compression: EXR_COMPRESSION_PIZ, channels: ["B", "G", "R"], tile: tile) { _, c, x, y in
                c == "R" ? Float(x) / 50 : c == "G" ? Float(y) / 35 : Float(x ^ y) / 64
            }
            let f = try EXRFile(url: url)
            return try f.decode(part: 0, layer: f.parts[0].layers[0], maxSide: 50, seconds: 5)
        }
        let a = try image(0), b = try image(16)
        XCTAssertEqual([a.width, a.height], [50, 35])
        XCTAssertEqual(a.rgba, b.rgba)
    }

    // MARK: text

    func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return Int(info.ledger_phys_footprint_peak) / 1_000_000
    }

    /// 16 MB of empty lines used to take 1.3 GB (measured in Release); an extension is stopped before that.
    func testSubtitlesWithMillionsOfLinesStaySmall() {
        let cue = "1\n00:00:01,000 --> 00:00:02,000\nx\n"
        for (ext, text) in [("srt", cue + String(repeating: "\n", count: 8_000_000)), ("srt", cue + String(repeating: "y\n", count: 2_000_000)),
                            ("vtt", "WEBVTT\n\n" + String(repeating: "a\n\n", count: 1_000_000))] {
            let before = footprintMB()
            let doc = SubtitleParser.parse(text, fileExtension: ext)
            XCTAssertEqual(doc.cues.count, ext == "srt" ? 1 : 0)
            XCTAssertLessThan(footprintMB() - before, 200, "\(ext) of \(text.utf8.count) bytes")
        }
    }

    /// en.srt (6 two-line cues) showed cues 1-4 in a fixed box; a 2-cue .vtt left empty striped rows.
    @MainActor
    func testSubtitleTableFitsItsRows() {
        func cues(_ n: Int, lines: Int) -> [SubtitleCue] {
            let body = (1...n).map { i in "\(i)\n00:00:\(String(format: "%02d", i)),000 --> 00:00:\(String(format: "%02d", i + 1)),000\n"
                + Array(repeating: "line", count: lines).joined(separator: "\n") + "\n" }.joined(separator: "\n")
            return SubtitleParser.parse(body, fileExtension: "srt").cues
        }
        let six = SubtitleTable(cues: cues(6, lines: 2))
        let rows = (0..<6).reduce(CGFloat(0)) { $0 + six.rowHeight($1) + six.table.intercellSpacing.height }
        XCTAssertEqual(six.rowHeight(0), 36)
        XCTAssertGreaterThanOrEqual(six.fittingHeight, rows + 24, "every row and the header fit")
        let two = SubtitleTable(cues: cues(2, lines: 1))
        XCTAssertLessThan(two.fittingHeight, 100, "no empty rows under a short file")
        XCTAssertEqual(SubtitleTable(cues: cues(400, lines: 2)).fittingHeight, SubtitleTable.maxHeight, "long files scroll inside the table")
    }

    func testSubtitleMarkup() {
        func srt(_ s: String) -> String { SubtitleParser.parse("1\n00:00:01,000 --> 00:00:02,000\n\(s)\n", fileExtension: "srt").cues[0].text }
        XCTAssertEqual(srt("{\\an8}Merhaba"), "Merhaba")
        XCTAssertEqual(srt("{\\an8}{\\pos(10,20)}<i>İki</i> {\\i1}kod{\\i0}"), "İki kod")
        XCTAssertEqual(srt("{not a code} a { b"), "{not a code} a { b")
        XCTAssertEqual(srt("{\\never closed"), "{\\never closed")
        XCTAssertEqual(srt("3 < 5 and 5 < 7"), "3 < 5 and 5 < 7")
        XCTAssertEqual(srt("<font color=\"#fff\">ğ</font>&amp;lt;&lt;"), "ğ&lt;<")
        let far = "<" + String(repeating: "x", count: 300) + ">"
        XCTAssertEqual(srt(far), far)
        XCTAssertEqual(SubtitleParser.stripTags("<v.loud Ayşe>Selam</v>").1, "Ayşe")
    }

    /// Finder's preview pane is about 320 pt wide: the main content has to stay readable there.
    @MainActor
    func testNarrowPreviewsKeepTheMainContent() async throws {
        let subs = try await MediaPreview.makeView(for: previewInput(fixture("subs/sample.srt")))
        let table = try XCTUnwrap(descendants(subs).compactMap { $0 as? NSTableView }.first)
        func textWidth() throws -> CGFloat {
            let i = table.column(withIdentifier: NSUserInterfaceItemIdentifier("text"))
            return table.rect(ofColumn: i).intersection(table.visibleRect).width
        }
        let narrow = try XCTUnwrap(Offscreen.png(of: subs, size: CGSize(width: 320, height: 480)))
        XCTAssertGreaterThan(try textWidth(), 120)
        XCTAssertNil(Golden.checkImage(narrow, golden: golden("previews/narrow_subs_sample.srt.png")))
        _ = Offscreen.png(of: subs, size: CGSize(width: 800, height: 600))
        XCTAssertGreaterThan(try textWidth(), 400)
        XCTAssertFalse(table.tableColumns.contains { $0.isHidden })

        let audio = try await MediaPreview.makeView(for: previewInput(fixture("audio/sample.flac")))
        func valueWidth() throws -> CGFloat {
            let field = try XCTUnwrap(descendants(audio).compactMap { $0 as? NSTextField }.first { $0.stringValue.hasPrefix("FLAC") })
            let inPage = field.convert(field.bounds, to: audio)
            return inPage.intersection(audio.bounds).width
        }
        XCTAssertNotNil(Offscreen.png(of: audio, size: CGSize(width: 320, height: 600)))
        XCTAssertGreaterThan(try valueWidth(), 120)
        XCTAssertNotNil(Offscreen.png(of: audio, size: CGSize(width: 800, height: 600)))
        XCTAssertGreaterThan(try valueWidth(), 120)
        // A note wraps instead of being cut after its first line.
        let ps = try await MediaPreview.makeView(for: previewInput(fixture("eps/plain.ps")))
        XCTAssertNotNil(Offscreen.png(of: ps, size: CGSize(width: 320, height: 480)))
        let note = try XCTUnwrap(descendants(ps).compactMap { $0 as? NSTextField }.first { $0.stringValue.hasPrefix("No embedded preview") })
        XCTAssertGreaterThan(note.frame.height, 40)
        // Every other kind still draws at this size.
        for (name, kind) in mediaFixtures where kind != .matroska {
            let view = try await MediaPreview.makeView(for: previewInput(fixture(name)))
            XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 320, height: 480)), name)
        }
    }

    // MARK: WebKit loads

    /// The player's block list must compile and really stop a request. A web view without it is the
    /// control: its request arrives.
    @MainActor
    func testContentRulesCompileAndBlockLoads() async throws {
        let rules = await WebPage.ruleList(allowingBlobs: true)
        let list = try XCTUnwrap(rules)
        final class Counter: @unchecked Sendable { let lock = NSLock(); var n = 0; func hit() { lock.withLock { n += 1 } }; var value: Int { lock.withLock { n } } }
        let hits = Counter()
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { c in hits.hit(); c.cancel() }
        let ready = expectation(description: "listening")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.start(queue: .global())
        defer { listener.cancel() }
        await fulfillment(of: [ready], timeout: 10)
        let port = try XCTUnwrap(listener.port?.rawValue)
        func load(blocked: Bool) async throws {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            if blocked { config.userContentController.add(list) }
            let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 100, height: 100), configuration: config)
            web.loadHTMLString("<img src=\"http://127.0.0.1:\(port)/\(blocked).png\"><script>try{new WebSocket('ws://127.0.0.1:\(port)/')}catch(e){}</script>", baseURL: nil)
            let deadline = Date().addingTimeInterval(blocked ? 1.5 : 10)
            while Date() < deadline && (blocked || hits.value == 0) { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        try await load(blocked: true)
        XCTAssertEqual(hits.value, 0)
        try await load(blocked: false)
        XCTAssertGreaterThan(hits.value, 0, "control: without the rules the request arrives")
    }

    /// The EXR header shows a few string attributes: file text, masked like every text viewer.
    func testEXRAttributeFactsAreMasked() {
        let facts = EXRViewController.attributeFacts([
            ("owner", "Ada"), ("comments", "upload to https://r:FAKEexrURL0001@render.example.invalid"), ("chromaticities", "x"),
        ])
        XCTAssertEqual(facts.count, 2)
        XCTAssertEqual(facts.first, "owner: Ada")
        XCTAssertFalse(facts.joined().contains("FAKEexrURL0001"), facts.joined())
    }
}

func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
