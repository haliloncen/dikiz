import AppKit
import Core
import Network
import RenderKit
import WebKit
import XCTest
@testable import MarkdownCore

/// Fixture name -> document kind, as `DocumentKind.detect` resolves it.
let allFixtures: [(name: String, kind: DocumentKind)] = [
    ("notes.md", .markdown), ("sample.mdx", .mdx), ("sample.qmd", .rmarkdown), ("flow.mmd", .mermaidFile), ("multi.mmd", .mermaidFile),
    ("notebook.ipynb", .notebook), ("page.mhtml", .mhtml), ("ls-like.1", .man), ("tool.8", .man), ("rotated.1", .man),
    ("feed.rss", .feed), ("feed.atom", .feed), ("subs.opml", .feed),
    ("github.md", .markdown), ("chromium.mhtml", .mhtml), ("media.rss", .feed), ("xhtml.atom", .feed),
    ("sensors.tutorial", .docc),
]

/// Deterministic generator so that a failing mutation can be reproduced (SplitMix64).
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func mutate(_ data: Data, case i: Int, rng: inout SeededRNG) -> Data {
    var b = [UInt8](data)
    guard !b.isEmpty else { return data }
    switch i % 5 {
    case 0: // truncation
        b = Array(b.prefix(Int.random(in: 0..<b.count, using: &rng)))
    case 1: // random bytes
        for _ in 0..<8 { b[Int.random(in: 0..<b.count, using: &rng)] = UInt8.random(in: 0...255, using: &rng) }
    case 2: // single bit flips
        for _ in 0..<24 { b[Int.random(in: 0..<b.count, using: &rng)] ^= 1 << UInt8.random(in: 0..<8, using: &rng) }
    case 3: // a repeated slice (deep nesting, repeated delimiters)
        let start = Int.random(in: 0..<b.count, using: &rng)
        let slice = Array(b[start..<min(b.count, start + Int.random(in: 1...12, using: &rng))])
        let times = Int.random(in: 50...600, using: &rng)
        b.insert(contentsOf: Array(repeatElement(slice, count: times).joined()), at: start)
    default: // digits become huge numbers
        if let at = b.indices.filter({ (48...57).contains(b[$0]) }).randomElement(using: &rng) {
            b.replaceSubrange(at...at, with: Array("99999999999999999999".utf8))
        } else {
            b.removeSubrange(0..<(b.count / 2))
        }
    }
    return Data(b)
}

final class FuzzTests: XCTestCase {
    /// 200 mutations per fixture through the preview HTML and the thumbnail path.
    func testMutatedFixturesNeverCrashHangOrLeakScripts() throws {
        for (index, fixtureEntry) in allFixtures.enumerated() {
            let original = try Data(contentsOf: fixture(fixtureEntry.name))
            let ext = (fixtureEntry.name as NSString).pathExtension
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mdfuzz-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            var rng = SeededRNG(state: UInt64(index) &* 7919 &+ 42)
            var slowest = 0.0
            for i in 0..<200 {
                let data = mutate(original, case: i, rng: &rng)
                let start = Date()
                let page = DocumentRenderer.page(data: data, kind: fixtureEntry.kind, fileName: fixtureEntry.name, language: "en")
                let url = dir.appendingPathComponent("\(i).\(ext)")
                try data.write(to: url)
                if let blocks = try MarkdownThumbnails.blocks(for: url, kind: fixtureEntry.kind) {
                    let layout = ThumbLayout(size: CGSize(width: 197, height: 256), blocks: blocks)
                    XCTAssertNotNil(draw(layout), "\(fixtureEntry.name) #\(i)")
                }
                let elapsed = Date().timeIntervalSince(start)
                slowest = max(slowest, elapsed)
                XCTAssertLessThan(elapsed, 1, "\(fixtureEntry.name) mutation \(i) is slow")
                XCTAssertNil(page.html.range(of: "<script", options: .caseInsensitive), "\(fixtureEntry.name) mutation \(i)")
                XCTAssertNil(page.html.range(of: "<iframe", options: .caseInsensitive), "\(fixtureEntry.name) mutation \(i)")
                XCTAssertTrue(page.html.contains("script-src 'none'"), "\(fixtureEntry.name) mutation \(i) lost the CSP")
                if fixtureEntry.kind == .markdown {
                    XCTAssertNil(page.html.rangeOfCharacter(from: CharacterSet(charactersIn: "\u{E000}\u{E001}")), "\(fixtureEntry.name) mutation \(i) leaks a math token")
                }
            }
            print("PERF fuzz \(fixtureEntry.name): slowest of 200 = \(Int(slowest * 1000)) ms")
        }
    }

    private func draw(_ layout: ThumbLayout) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: 197, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        layout.draw(in: ctx)
        return ctx.makeImage()
    }
}

final class GoldenTests: XCTestCase {
    static let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/golden")

    /// The page CSS takes the accent from `Theme` and its radii and banner hues from the chrome tokens; the CSP stays inline-only.
    func testStylesheetCarriesChromeTokens() {
        let css = MarkdownPage.css
        XCTAssertTrue(css.contains("--dk-accent:#2E6BD9"), "light Theme accent")
        XCTAssertTrue(css.contains("--dk-accent:#669EFF"), "dark Theme accent")
        XCTAssertTrue(css.contains("--dk-chip-bg:color-mix(in srgb,var(--dk-accent) 14%,transparent)"))
        XCTAssertTrue(css.contains("--dk-edge:rgba(255,255,255,.16)") && css.contains("--dk-edge:rgba(0,0,0,.10)"))
        XCTAssertTrue(css.contains(".dk-floating{") && css.contains("@media (prefers-contrast:more){.dk-floating{background:Canvas"))
        XCTAssertFalse(css.contains("url("), "nothing in the stylesheet loads")
        XCTAssertEqual(MarkdownPage.csp, "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; media-src data:; script-src 'none'; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'")
    }

    func testPreviewHTML() throws {
        for entry in allFixtures {
            let page = DocumentRenderer.page(data: try Data(contentsOf: fixture(entry.name)), kind: entry.kind, fileName: entry.name, language: "en")
            // The shared stylesheet is not part of the golden (it would hide content diffs in noise).
            let html = page.html.replacingOccurrences(of: MarkdownPage.css, with: "/* MarkdownPage.css */")
                // Token colours belong to Highlight (covered by testCodeIsColouredThroughTheCodeLaneAPI).
                .replacingOccurrences(of: "<span style=\"--[^\"]*\">([^<]*)</span>", with: "$1", options: .regularExpression)
            XCTAssertNil(html.rangeOfCharacter(from: CharacterSet(charactersIn: "\u{E000}\u{E001}")), "\(entry.name) leaks a math token")
            if let diff = Golden.checkText(html, golden: GoldenTests.dir.appendingPathComponent(entry.name + ".html")) {
                XCTFail("\(entry.name): \(diff)")
            }
        }
    }

    func testThumbnails() throws {
        for entry in allFixtures where entry.name != "rotated.1" {
            let png = try XCTUnwrap(thumbnailPNG(entry.name), entry.name)
            if let diff = Golden.checkImage(png, golden: GoldenTests.dir.appendingPathComponent(entry.name + ".png")) {
                XCTFail("\(entry.name): \(diff)")
            }
        }
    }
}

func thumbnailPNG(_ name: String) throws -> Data? {
    let input = ThumbnailInput(url: fixture(name), maximumSize: CGSize(width: 256, height: 256), scale: 1, contentType: nil)
    guard let drawing = try MarkdownThumbnails.drawing(for: input) else { return nil }
    return ThumbnailCanvas.png(of: drawing, scale: 1)
}

final class PreviewSmokeTests: XCTestCase {
    /// Waits until the bootstrap script has finished (or the timeout passes).
    @MainActor
    private func waitUntilDone(_ web: WKWebView, scripted: Bool, timeout: TimeInterval = 20) async throws {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            let probe = scripted ? "document.body.hasAttribute('\(MarkdownScripts.doneAttribute)')" : "document.readyState === 'complete' && !!document.body"
            if !web.isLoading, try await eval(web, probe) as? Bool == true { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("page did not finish in \(timeout) s")
    }

    @MainActor
    private func eval(_ web: WKWebView, _ js: String) async throws -> Any? {
        try await web.callAsyncJavaScript("return (\(js));", arguments: [:], in: nil, contentWorld: .defaultClient)
    }

    @MainActor
    func testMathAndMermaidRenderOffline() async throws {
        let page = try DocumentRenderer.page(for: fixture("notes.md"), language: "en")
        XCTAssertTrue(page.needsMath && page.needsMermaid)
        let web = await MarkdownPreview.webView(for: page)
        try await waitUntilDone(web, scripted: true)
        let math = try await eval(web, "document.querySelectorAll('math').length") as? Int
        XCTAssertGreaterThanOrEqual(math ?? 0, 2, "KaTeX rendered MathML")
        let svg = try await eval(web, "document.querySelectorAll('.mermaid-svg svg').length") as? Int
        XCTAssertEqual(svg, 1, "Mermaid rendered one diagram")
        let failed = try await eval(web, "document.querySelectorAll('.mermaid-block.failed').length") as? Int
        XCTAssertEqual(failed, 0)
    }

    @MainActor
    func testBrokenMermaidShowsSourceAndError() async throws {
        let page = DocumentRenderer.page(text: "```mermaid\nflowchart LR\n  A --> [[[\n```\n", kind: .markdown, fileName: "x.md", language: "en")
        let web = await MarkdownPreview.webView(for: page)
        try await waitUntilDone(web, scripted: true)
        let failed = try await eval(web, "document.querySelectorAll('.mermaid-block.failed').length") as? Int
        XCTAssertEqual(failed, 1)
        let open = try await eval(web, "document.querySelector('details.mermaid-source').open") as? Bool
        XCTAssertEqual(open, true, "the source stays visible")
    }

    /// Defence in depth: a hostile page that skipped the sanitizer and the CSP still cannot run
    /// its scripts or reach a server (loopback listener on a random port).
    @MainActor
    func testHostilePageCannotRunScriptsOrLoad() async throws {
        let listener = try NWListener(using: .tcp)
        let hits = HitCounter()
        listener.newConnectionHandler = { c in hits.add(); c.cancel() }
        let ready = expectation(description: "listener ready")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.start(queue: DispatchQueue(label: "dikiz.test.listener"))
        defer { listener.cancel() }
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port?.rawValue)
        let base = "http://127.0.0.1:\(port)"
        let html = """
        <!DOCTYPE html><html><head><link rel="stylesheet" href="\(base)/a.css"><script>document.title='hacked'</script></head>
        <body onload="document.title='hacked'"><p id="p">x</p><img src="\(base)/b.png" onerror="document.title='hacked'">
        <iframe src="\(base)/c.html"></iframe><script src="\(base)/d.js"></script></body></html>
        """
        let web = await MarkdownPreview.webView(for: RenderedPage(html: html, title: "t", kind: "markdown"))
        try await waitUntilDone(web, scripted: false)
        try await Task.sleep(nanoseconds: 700_000_000)
        let title = try await eval(web, "document.title") as? String
        XCTAssertEqual(title, "", "document scripts must not run")
        XCTAssertEqual(hits.value, 0, "nothing may reach the network")

        // Positive control: the same page in an unprotected web view does both, so the checks above mean something.
        let open = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        open.loadHTMLString(html, baseURL: nil)
        let end = Date().addingTimeInterval(10)
        while hits.value == 0 && Date() < end { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertGreaterThan(hits.value, 0, "the listener is reachable from an unprotected page")
        // The inline script waits for the stylesheet request, so the title changes a little later.
        let titleEnd = Date().addingTimeInterval(10)
        var openTitle: String?
        repeat {
            openTitle = try? await eval(open, "document.title") as? String
            if openTitle == "hacked" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        } while Date() < titleEnd
        XCTAssertEqual(openTitle, "hacked", "the scripts run in an unprotected page")
    }

    /// Collapsed borders with zebra rows took WebKit 24 s for this table.
    @MainActor
    func testTableWithTenThousandRowsIsQuick() async throws {
        let rows = (0..<10_000).map { "| row \($0) | value | text |" }.joined(separator: "\n")
        let start = Date()
        let page = DocumentRenderer.page(text: "| a | b | c |\n|---|---|---|\n" + rows + "\n", kind: .markdown, fileName: "t.md", language: "en")
        let web = await MarkdownPreview.webView(for: page)
        try await waitUntilDone(web, scripted: false, timeout: 60)
        let height = try await eval(web, "document.querySelector('table').offsetHeight") as? Int // forces layout
        let seconds = Date().timeIntervalSince(start)
        print(String(format: "PERF table 10000 rows: %.2f s", seconds))
        XCTAssertGreaterThan(height ?? 0, 10_000)
        XCTAssertLessThan(seconds, Limits.previewFirstContentBudget)
    }

    /// Archived pages get the browser's white canvas in dark mode; our own pages follow the theme.
    @MainActor
    func testArchivedPageIsReadableInDarkMode() async throws {
        let mhtml = "Content-Type: text/html\r\n\r\n<!DOCTYPE html><html><body><p style=\"height:300px\">text</p></body></html>"
        func backgroundBrightness(_ page: RenderedPage) async throws -> CGFloat {
            let web = await MarkdownPreview.webView(for: page, frame: NSRect(x: 0, y: 0, width: 400, height: 300), appearance: NSAppearance(named: .darkAqua))
            try await waitUntilDone(web, scripted: false)
            let config = WKSnapshotConfiguration()
            config.afterScreenUpdates = true
            let image = try await web.takeSnapshot(configuration: config)
            let rep = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            let colour = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide - 4, y: rep.pixelsHigh - 4)?.usingColorSpace(.sRGB))
            return colour.alphaComponent * colour.brightnessComponent
        }
        let archive = try await backgroundBrightness(DocumentRenderer.page(data: Data(mhtml.utf8), kind: .mhtml, fileName: "a.mhtml", language: "en"))
        XCTAssertGreaterThan(archive, 0.95)
        let dark = mhtml.replacingOccurrences(of: "<body>", with: "<body style=\"background:#102030\">")
        let ownBackground = try await backgroundBrightness(DocumentRenderer.page(data: Data(dark.utf8), kind: .mhtml, fileName: "a.mhtml", language: "en"))
        XCTAssertLessThan(ownBackground, 0.3, "the page's own background still covers the window")
        let markdown = try await backgroundBrightness(DocumentRenderer.page(text: "x", kind: .markdown, fileName: "a.md", language: "en"))
        XCTAssertLessThan(markdown, 0.3)
    }

    @MainActor
    func testMakeViewRendersEveryFixture() async throws {
        for entry in allFixtures {
            let input = PreviewInput(url: fixture(entry.name), contentType: "public.data", catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings())
            let view = try await MarkdownPreview.makeView(for: input)
            let web = try XCTUnwrap(view as? WKWebView, entry.name)
            let page = try DocumentRenderer.page(for: fixture(entry.name))
            try await waitUntilDone(web, scripted: page.needsMath || page.needsMermaid)
            let length = try await eval(web, "document.body.innerText.length") as? Int
            XCTAssertGreaterThan(length ?? 0, 20, entry.name)
        }
    }

    @MainActor
    func testSecretFilesShowACardAndNoThumbnail() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fake-\(UUID().uuidString).md")
        // Synthetic, not a key.
        try Data("-----BEGIN OPENSSH PRIVATE KEY-----\nMIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678\n".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let input = PreviewInput(url: url, contentType: "public.data", catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings())
        let view = try await MarkdownPreview.makeView(for: input)
        XCTAssertFalse(view is WKWebView)
        XCTAssertEqual((view as? CardView)?.kind, .withheld)
        // Declines by throwing, so that the text thumbnail fallback does not draw the file either.
        XCTAssertThrowsError(try MarkdownThumbnails.drawing(for: ThumbnailInput(url: url, maximumSize: CGSize(width: 256, height: 256), scale: 1, contentType: nil)))
    }
}

final class HitCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

/// Medians of 7 warm runs in this (debug) test build; the numbers are printed as "PERF ...".
final class PerformanceTests: XCTestCase {
    private func median(_ name: String, _ body: () throws -> Void) rethrows -> Double {
        try body()
        var runs: [Double] = []
        for _ in 0..<7 {
            let start = DispatchTime.now().uptimeNanoseconds
            try body()
            runs.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
        }
        let m = runs.sorted()[runs.count / 2]
        print(String(format: "PERF %@: median %.1f ms", name, m))
        return m
    }

    func testThumbnailsWithinTextBudget() throws {
        for entry in allFixtures where entry.name != "rotated.1" {
            let ms = try median("thumbnail \(entry.name)") { _ = try thumbnailPNG(entry.name) }
            XCTAssertLessThanOrEqual(ms, 50, entry.name)
        }
    }

    func testFixturePagesAndOneMegabyteMarkdown() throws {
        for name in ["notes.md", "notebook.ipynb", "page.mhtml", "ls-like.1", "feed.rss"] {
            _ = try median("page \(name)") { _ = try DocumentRenderer.page(for: fixture(name), language: "en") }
        }
        let unit = try String(contentsOf: fixture("notes.md"), encoding: .utf8).components(separatedBy: "\n---\n").dropFirst().joined(separator: "\n")
        var big = ""
        while big.utf8.count < 1_000_000 { big += unit + "\n\n" }
        let ms = try median("page 1 MB markdown") { _ = DocumentRenderer.page(text: big, kind: .markdown, fileName: "big.md", language: "en") }
        // Budget: first content within the preview budget (the page is shown after this step).
        XCTAssertLessThan(ms, Limits.previewFirstContentBudget * 1000)
    }
}
