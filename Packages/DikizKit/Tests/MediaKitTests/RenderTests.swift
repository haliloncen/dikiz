import AppKit
import COpenEXR
import Core
import RenderKit
import XCTest
@testable import MediaKit

/// Preview and thumbnail output for every row, with PNG goldens (2% tolerance).
final class RenderTests: XCTestCase {
    override func setUp() { L10n.forcedLanguage = "en" }
    override func tearDown() { L10n.forcedLanguage = nil }

    /// Rows whose thumbnail is expected; the rest decline (plain icon).
    static let thumbnails: [String: String?] = [
        "subs/sample.srt": "SRT", "subs/sample.vtt": "VTT", "subs/sample.ass": "ASS", "subs/sample.sbv": "SBV",
        "images/sample.qoi": "QOI", "images/sample8.pcx": "PCX", "images/sample.xbm": "XBM", "images/sample.xpm": "XPM",
        "images/sample.wbmp": "WBMP", "images/sample.apng": "APNG", "images/sample.psb": "PSB",
        "eps/dos_tiff.eps": "EPS", "eps/epsi.epsi": "EPSI", "eps/photoshop.eps": "EPS",
        "fonts/sample.woff": "WOFF", "fonts/sample.woff2": "WOFF2",
        "audio/sample.flac": nil, "audio/sample.ogg": nil, "audio/sample.opus": nil,
        "midi/sample.mid": "MIDI", "midi/sample.rmi": "MIDI",
        // Without a picture (2026-12-19, measured: Finder showed nothing after the decline): the
        // waveform, the PostScript program's first lines, a facts card.
        "audio/nocover.flac": "FLAC", "eps/plain.ps": "PS", "matroska/sample.webm": "WEBM",
    ]

    func testThumbnailsMatchGoldens() throws {
        for (name, badge) in RenderTests.thumbnails.sorted(by: { $0.key < $1.key }) {
            guard let d = try MediaThumbnails.drawing(for: thumbnailInput(fixture(name))) else { XCTFail("no thumbnail for \(name)"); continue }
            XCTAssertEqual(d.badge, badge, name)
            XCTAssertLessThanOrEqual(max(d.contextSize.width, d.contextSize.height), 256, name)
            let image = try XCTUnwrap(png(d), name)
            XCTAssertNil(Golden.checkImage(image, golden: golden("thumbs/" + name.replacingOccurrences(of: "/", with: "_") + ".png")), name)
        }
        // Nothing readable: decline instead of drawing a made-up icon.
        var flacHead = try Data(contentsOf: fixture("audio/nocover.flac"))
        flacHead = flacHead.prefix(min(flacHead.count, 120)) // STREAMINFO only: no audio frame decodes
        let undecodable = try? MediaThumbnails.drawing(for: thumbnailInput(try tempFile(flacHead, ext: "flac")))
        XCTAssertNil(undecodable ?? nil)
        XCTAssertNotNil(try MediaThumbnails.drawing(for: thumbnailInput(fixture("matroska/sample.mka")))) // cover attachment
    }

    /// The cards' text, which the 2% pixel goldens above would not notice ("3 func" passed as "2 func").
    func testThumbnailCardText() throws {
        XCTAssertEqual(MatroskaRender.thumbnailFacts(try MatroskaInfo.read(url: fixture("matroska/sample.webm"))),
                       ["VP9 · 64×48 · 10 fps", "Opus · 48 kHz", "0.508 s"])
        let flac = AudioRender.thumbnailText(try XiphMetadata.read(url: fixture("audio/nocover.flac")), url: fixture("audio/nocover.flac"))
        XCTAssertEqual([flac.title, flac.detail], ["Dikiz Sınaması", "FLAC · 0.500 s"])
        let untitled = AudioRender.thumbnailText(XiphMetadata(), url: URL(fileURLWithPath: "/tmp/field recording.ogg"))
        XCTAssertEqual([untitled.title, untitled.detail], ["field recording", ""])
        // NTSC rates as ffprobe shows them; the preview's track rows use the same formatter.
        XCTAssertEqual([41_708_333, 33_366_667, 16_683_333, 40_000_000, 100_000_000].map { Fmt.fps(frameNanoseconds: $0) },
                       ["23.976 fps", "29.97 fps", "59.94 fps", "25 fps", "10 fps"])
        // Quiet audio stays quiet on the card: the scale never drops below -12 dBFS.
        XCTAssertEqual(AudioRender.thumbnailScale([0.01, 0.004]), 0.25)
        XCTAssertEqual(AudioRender.thumbnailScale([0.8, 0.1]), 0.8)
        XCTAssertEqual(AudioRender.thumbnailScale([]), 0.25)
        // The subtitle card names the voice like the preview table does.
        let vtt = try SubtitleRender.load(fixture("subs/sample.vtt")).doc.cues
        XCTAssertEqual(vtt.map { SubtitleRender.shownText($0, maxCharacters: 400) }, ["Ayşe: Selam Ali", "İki\nsatır"])
    }

    func testEXRThumbnailAndPreview() async throws {
        let url = try exrFile(width: 64, height: 32, compression: EXR_COMPRESSION_DWAA, channels: ["B", "G", "R", "depth.Z"]) { _, c, x, y in
            c == "R" ? Float(x) / 63 : c == "G" ? Float(y) / 31 : c == "B" ? 0.2 : Float(x)
        }
        let d = try XCTUnwrap(try MediaThumbnails.drawing(for: thumbnailInput(url)))
        XCTAssertEqual(d.badge, "EXR")
        XCTAssertNil(Golden.checkImage(try XCTUnwrap(png(d)), golden: golden("thumbs/exr.png")))
        let view = try await MediaPreview.makeView(for: previewInput(url))
        try await MainActor.run {
            let layers = descendants(view).compactMap { $0 as? ClusterPullDown }
            XCTAssertEqual(layers.first?.items, ["RGBA", "depth"])
            XCTAssertTrue(descendants(view).contains { $0 is NSSlider })
            // The controls float in one cluster at the bottom, over the image.
            XCTAssertEqual(descendants(view).filter { $0 is FloatingCluster }.count, 1)
            let png = Offscreen.png(of: view, size: CGSize(width: 640, height: 420))
            XCTAssertNil(Golden.checkImage(try XCTUnwrap(png), golden: golden("previews/exr.png")))
        }
    }

    @MainActor
    func descendants(_ v: NSView) -> [NSView] { v.subviews.flatMap { [$0] + descendants($0) } }

    @MainActor
    func texts(_ v: NSView) -> String {
        descendants(v).compactMap { ($0 as? NSTextField)?.stringValue ?? ($0 as? NSTextView)?.string }.joined(separator: "\n")
    }

    /// Previews whose layout is fully static; audio and Matroska (async waveform, WebKit) are checked by content only.
    @MainActor
    func testPreviewsMatchGoldens() async throws {
        for name in ["subs/sample.srt", "subs/sample.ass", "images/sample.qoi", "images/sample.xpm", "eps/dos_tiff.eps", "eps/plain.ps",
                     "fonts/sample.woff2", "midi/sample.mid"] {
            let view = try await MediaPreview.makeView(for: previewInput(fixture(name)))
            let image = try XCTUnwrap(Offscreen.png(of: view, size: CGSize(width: 800, height: 600)), name)
            XCTAssertNil(Golden.checkImage(image, golden: golden("previews/" + name.replacingOccurrences(of: "/", with: "_") + ".png")), name)
        }
    }

    @MainActor
    func testPreviewContent() async throws {
        let flac = try await MediaPreview.makeView(for: previewInput(fixture("audio/sample.flac")))
        let t = texts(flac)
        for s in ["Dikiz Sınaması", "Synthetic — Fixtures", "22.1 kHz", "Duration", "0.500 s"] { XCTAssertTrue(t.contains(s), s) }
        let webm = try await MediaPreview.makeView(for: previewInput(fixture("matroska/sample.webm")))
        let w = texts(webm)
        for s in ["Dikiz WebM", "VP9 · 64 × 48", "Opus · 48 kHz"] { XCTAssertTrue(w.contains(s), s) }
        // Every fixture gives its own preview: no error card (its subtitle), and it draws.
        for (name, _) in mediaFixtures {
            let v = try await MediaPreview.makeView(for: previewInput(fixture(name)))
            XCTAssertFalse(texts(v).contains("could not be shown"), name)
            XCTAssertNotNil(Offscreen.png(of: v), name)
        }
    }

    @MainActor
    func testTurkishUI() async throws {
        L10n.forcedLanguage = "tr"
        let view = try await MediaPreview.makeView(for: previewInput(fixture("midi/sample.mid")))
        let t = texts(view)
        XCTAssertTrue(t.contains("Süre"))
        XCTAssertTrue(t.contains("D minör"))
        // Play is the round floating button over the piano roll, named for VoiceOver.
        let play = try XCTUnwrap(descendants(view).compactMap { $0 as? ClusterButton }.first)
        XCTAssertEqual(play.label, "Çal")
        XCTAssertEqual(play.symbol, "play.fill")
        let cluster = try XCTUnwrap(descendants(view).compactMap { $0 as? FloatingCluster }.first)
        XCTAssertTrue(descendants(cluster).contains { $0 === play })
    }

    /// Secrets never reach the screen: an .srt or a PostScript body with a (synthetic) key marker.
    @MainActor
    func testSecretsAreMasked() async throws {
        let marker = "-----BEGIN RSA " + "PRIVATE KEY-----", key = "MIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678"
        let srt = try tempFile(Data("1\n00:00:01,000 --> 00:00:02,000\n\(marker)\n\(key)\n".utf8), ext: "srt")
        XCTAssertNil(try MediaThumbnails.drawing(for: thumbnailInput(srt)))
        let v = try await MediaPreview.makeView(for: previewInput(srt))
        XCTAssertFalse(texts(v).contains("MIIfakefake"))
        let ps = try tempFile(Data("%!PS-Adobe-3.0\n%%Title: (x)\n%%EndComments\n% \(marker)\n% \(key)\nshowpage\n".utf8), ext: "ps")
        let p = try await MediaPreview.makeView(for: previewInput(ps))
        XCTAssertFalse(texts(p).contains("MIIfakefake"))
    }

    @MainActor
    func testUnreadableFileGivesACard() async throws {
        let bad = try tempFile(Data("qoif\u{0}\u{0}".utf8), ext: "qoi")
        let v = try await MediaPreview.makeView(for: previewInput(bad))
        XCTAssertTrue(texts(v).contains(bad.lastPathComponent))
        XCTAssertNil(try MediaThumbnails.drawing(for: thumbnailInput(bad)))
    }

    func testEmbeddedImageAPIForOtherLanes() throws {
        let data = try Data(contentsOf: fixture("images/ref/sample.qoi.png"))
        let d = try XCTUnwrap(MediaThumbnails.embeddedImage(data, maximumSize: CGSize(width: 128, height: 128), scale: 2, badge: "X"))
        XCTAssertEqual(d.contextSize.width / d.contextSize.height, 32.0 / 24.0, accuracy: 0.02)
        XCTAssertEqual(d.badge, "X")
        XCTAssertNil(MediaThumbnails.embeddedImage(Data("no".utf8), maximumSize: CGSize(width: 64, height: 64)))
    }

    /// The WebKit player really reads the fixtures from a Blob URL under the page's CSP (test
    /// process, not sandboxed; MediaPreview itself still needs network.client for WebKit).
    /// Audio is checked up to `canplay` (decoded data); WebKit holds video back while the page is
    /// not visible, so video is checked up to its metadata.
    @MainActor
    func testWebKitPlaysMatroskaFromBlob() async throws {
        for (name, video) in [("sample.webm", true), ("sample.mka", false)] {
            let url = fixture("matroska/" + name)
            let info = try MatroskaInfo.read(url: url)
            XCTAssertEqual(info.attachmentsElement != nil, !video)
            let player = WebMediaPlayer(url: url, mime: video ? "video/webm" : "audio/webm", isVideo: video, voiding: info.attachmentsElement)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = player.container
            window.orderBack(nil)
            let wanted = expectation(description: video ? "meta" : "canplay")
            var meta: [String: Any] = [:]
            var failed = false
            player.onEvent = { body in
                let e = body["e"] as? String
                if e == "meta" {
                    meta = body
                    player.web?.evaluateJavaScript("m.preload='auto'", completionHandler: nil)
                }
                if e == "error" { failed = true }
                if e == (video ? "meta" : "canplay") { wanted.fulfill() }
            }
            await player.start()
            await fulfillment(of: [wanted], timeout: 20)
            XCTAssertFalse(failed, name)
            XCTAssertEqual((meta["d"] as? Double) ?? 0, 0.5, accuracy: 0.1, name)
            if video { XCTAssertEqual(meta["w"] as? Int, 64, name) }
            player.stop()
            window.orderOut(nil)
        }
    }

    func testVoidElementKeepsLengthAcrossChunks() {
        var whole = Data((0..<40).map { UInt8($0) })
        WebMediaPlayer.applyVoid((offset: 10, length: 20), to: &whole, at: 0)
        XCTAssertEqual([UInt8](whole[10..<19]), [0xEC, 0x01, 0, 0, 0, 0, 0, 0, 11])
        var first = Data((0..<14).map { UInt8($0) }), second = Data((14..<40).map { UInt8($0) })
        WebMediaPlayer.applyVoid((offset: 10, length: 20), to: &first, at: 0)
        WebMediaPlayer.applyVoid((offset: 10, length: 20), to: &second, at: 14)
        XCTAssertEqual(first + second, whole)
    }
}
