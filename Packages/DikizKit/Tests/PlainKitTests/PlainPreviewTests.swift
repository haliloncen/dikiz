import AppKit
import Core
import RenderKit
import SecretSniff
import XCTest
@testable import PlainKit

final class PlainPreviewTests: PlainTestCase {
    func input(_ url: URL, settings: SharedSettings = SharedSettings()) -> PreviewInput {
        PreviewInput(url: url, contentType: "public.data", catalogEntryID: nil, catalogFamily: nil, settings: settings)
    }

    func document(_ url: URL, settings: SharedSettings = SharedSettings()) throws -> PlainPreview.Document {
        try PlainPreview.document(for: input(url, settings: settings))
    }

    static let fakeKey = "-----BEGIN OPENSSH PRIVATE KEY-----\nZmFrZS1rZXktZm9yLXRlc3RzLW9ubHktZmFrZS1rZXk=\n-----END OPENSSH PRIVATE KEY-----\n"

    // MARK: Routing

    func testSecretsShowOnlyTheCard() throws {
        // Name (foundation fixture), content, location, and content beyond the first 64 KB.
        guard case .secret(reason: "name", _) = try document(fixture("id_rsa")) else { return XCTFail("id_rsa") }
        guard case .secret(reason: "pem-private-key", _) = try document(scratch.write("deploy-key", Data(Self.fakeKey.utf8))) else { return XCTFail("content") }
        guard case .secret(reason: "location", _) = try document(scratch.write(".ssh/github", Data("x".utf8))) else { return XCTFail("location") }
        let padded = String(repeating: "harmless text line number one two three\n", count: 3000) + Self.fakeKey
        guard case .secret = try document(scratch.write("notes-with-key", Data(padded.utf8))) else { return XCTFail("deep key") }
    }

    @MainActor
    func testSecretShowsCardOnly() async throws {
        let view = try await PlainPreview.makeView(for: input(fixture("id_rsa")))
        XCTAssertTrue(view is CardView)
        XCTAssertNil(Golden.checkImage(try XCTUnwrap(Offscreen.png(of: view, size: CGSize(width: 520, height: 220))), golden: golden("secret-card.png")))
    }

    func testSmallCards() throws {
        guard case .card(let title, _, _, let kind) = try document(scratch.write("empty", Data())) else { return XCTFail() }
        XCTAssertEqual(title, "Empty file")
        XCTAssertEqual(kind, .info)
        guard case .card(let t2, _, _, let kind2) = try document(scratch.dir) else { return XCTFail() }
        XCTAssertEqual(t2, "Not a regular file")
        XCTAssertEqual(kind2, .unsupported)
    }

    func testTextStyles() throws {
        func style(_ url: URL) throws -> PlainPreview.TextStyle? {
            if case .text(_, _, _, let s) = try document(url) { return s }
            return nil
        }
        XCTAssertEqual(try style(fixture("Dockerfile")), .code)
        XCTAssertEqual(try style(fixture("Justfile")), .code)
        XCTAssertEqual(try style(fixture("deploy")), .code)
        XCTAssertEqual(try style(scratch.copy(fixture: "gitignore.fixture", as: ".gitignore")), .patterns)
        XCTAssertEqual(try style(scratch.copy(fixture: "codeowners.fixture", as: "CODEOWNERS")), .patterns)
        XCTAssertEqual(try style(fixture("LICENSE")), .plain)
        XCTAssertEqual(try style(fixture("notes")), .plain)
        XCTAssertEqual(try style(fixture("tr-cp1254.txt")), .plain)
    }

    func testEnvIsMaskedUnlessSwitchedOff() throws {
        let url = scratch.copy(fixture: "env.fixture", as: ".env")
        guard case .text(let t, _, let masked, _) = try document(url) else { return XCTFail() }
        XCTAssertEqual(masked, 4)
        XCTAssertFalse(t.text.contains("tok-123456"))
        XCTAssertTrue(PlainPreview.status(for: t, masked: masked).hasSuffix("values masked"))
        var settings = SharedSettings()
        settings.maskEnvValues = false
        guard case .text(let raw, _, let none, _) = try document(url, settings: settings) else { return XCTFail() }
        XCTAssertNil(none)
        XCTAssertTrue(raw.text.contains("tok-123456"))
    }

    /// The whole path for env files: nothing from a value reaches the document or the thumbnail.
    func testNoEnvValueLeaks() throws {
        let text = "#DB=secretvalue\nCREDS=\"{\n  \\\"a\\\": \\\"secretvalue\\\"\n}\"\nJSON={\n \"b\": \"secretvalue\"\n}\nKEY: secretvalue\nsecretvalue\n"
        for name in [".env", ".env.local", ".flaskenv", ".env~", ".env-prod", ".env_prod", "prod.env"] {
            let url = scratch.write(name, Data(text.utf8))
            guard case .text(let t, _, let masked, _) = try document(url) else { return XCTFail(name) }
            XCTAssertFalse(t.text.contains("secretvalue"), name)
            XCTAssertEqual(masked, 5, name)
            XCTAssertEqual(PlainThumbnails.thumbnailText(for: url)?.text, "CREDS=\"••••••\"\nJSON=••••••\nKEY: ••••••", name)
        }
        guard case .text(let envrc, _, _, _) = try document(scratch.write(".envrc", Data("use flake\nexport AWS_SECRET=secretvalue\n".utf8))) else { return XCTFail() }
        XCTAssertEqual(envrc.text, "use flake\nexport AWS_SECRET=••••••\n")
        // Templates are masked too (owner rule: no exceptions); a hex dump (vim swap file) would show the values.
        for name in [".env.example", ".env.sample", ".env.defaults", ".env.template", ".env.dist"] {
            let url = scratch.write(name, Data("KEY=fake-template-value\n".utf8))
            guard case .text(let template, _, let masked, _) = try document(url) else { return XCTFail(name) }
            XCTAssertEqual(template.text, "KEY=••••••\n", name)
            XCTAssertEqual(masked, 1, name)
            XCTAssertEqual(PlainThumbnails.thumbnailText(for: url)?.text, "KEY=••••••", name)
        }
        let swap = Data("b0VIM 9.0".utf8) + Data(repeating: 0, count: 4000) + Data("KEY=secretvalue".utf8)
        guard case .secret = try document(scratch.write("..env.swp", swap)) else { return XCTFail("swap file") }
        var shown = SharedSettings()
        shown.maskEnvValues = false
        guard case .binary = try document(scratch.write("..env.swp", swap), settings: shown) else { return XCTFail("unmasked swap file") }
    }

    /// The band counts bytes of the file, not of the decoded or masked text, in Finder's decimal units (the Dikiz bar
    /// under the preview writes the same size).
    func testBandCountsBytesRead() throws {
        func statusText(_ name: String, _ data: Data) throws -> String {
            guard case .text(let t, _, let masked, _) = try document(scratch.write(name, data)) else { return "not text" }
            return PlainPreview.status(for: t, masked: masked)
        }
        let env = Data(String(repeating: "SOME_KEY=a value that is much longer than its mask\n", count: (4 << 20) / 51).utf8)
        XCTAssertEqual(try statusText(".env", env), "UTF-8 · LF · 4.2 MB · values masked — Showing the first 2.1 MB of 4.2 MB")
        let utf16 = Data([0xFF, 0xFE]) + String(repeating: "satır: ğüşıöç\n", count: (3 << 20) / 28).data(using: .utf16LittleEndian)!
        XCTAssertEqual(try statusText("utf16-notes", utf16), "UTF-16LE · LF · 3.1 MB — Showing the first 2.1 MB of 3.1 MB")
        // The read limit cuts a surrogate pair in two.
        let emoji = Data([0xFF, 0xFE]) + String(repeating: "😀", count: 3 << 18).data(using: .utf16LittleEndian)!
        XCTAssertEqual(try statusText("emoji-notes", emoji), "UTF-16LE · 3.1 MB — Showing the first 2.1 MB of 3.1 MB")
    }

    /// Self-extracting installers: the script part as text, not the payload as MacRoman garbage.
    func testTextInFrontOfABinaryPayload() throws {
        for (name, textBytes) in [("short-stub", 600), ("installer", 10_000), ("long-installer", 150_000)] {
            let (data, textLength) = SyntheticBinaries.selfExtracting(textBytes: textBytes, payloadBytes: 300_000)
            let url = scratch.write(name, data)
            guard case .text(let t, _, _, let style) = try document(url) else { return XCTFail(name) }
            XCTAssertEqual(t.text.utf8.count, textLength, name)
            XCTAssertEqual(t.encodingName, "UTF-8", name)
            XCTAssertTrue(t.text.hasSuffix(">&2\n"), name)
            XCTAssertEqual(style, .code, name)
            let shown = PlainStrings.byteString(Int64(textLength)), total = PlainStrings.byteString(Int64(data.count))
            XCTAssertEqual(PlainPreview.status(for: t, masked: nil), "UTF-8 · LF · \(total) — Showing the first \(shown) of \(total) · the rest is binary data", name)
        }
        let (installer, _) = SyntheticBinaries.selfExtracting(textBytes: 10_000, payloadBytes: 60_000)
        XCTAssertEqual(PlainThumbnails.thumbnailText(for: scratch.write("installer", installer))?.encodingName, "UTF-8")
    }

    func testBinaryGetsHexOfFirst64KB() throws {
        let url = scratch.write("blob", SyntheticBinaries.blob(count: 200_000))
        guard case .binary(let info, let hex, let shown, let total) = try document(url) else { return XCTFail() }
        XCTAssertEqual(info.title, "Binary file")
        XCTAssertEqual(shown, 65_536)
        XCTAssertEqual(total, 200_000)
        XCTAssertEqual(hex.split(separator: "\n").count, 4096)
        XCTAssertEqual(PlainPreview.status(shownBytes: shown, totalBytes: total), "Showing the first 66 KB of 200 KB")
        // A Mach-O executable without an extension (public.unix-executable).
        let exe = scratch.write("tool", SyntheticBinaries.machO())
        guard case .binary(let exeInfo, _, _, _) = try document(exe) else { return XCTFail() }
        XCTAssertEqual(exeInfo.title, "Mach-O 64-bit executable")
    }

    func testLargeTextShowsBand() throws {
        let line = "0123456789 abcdefghij klmnopqrst uvwxyz\n"
        let url = scratch.write("big-notes", Data(String(repeating: line, count: (3 << 20) / line.utf8.count).utf8))
        guard case .text(let t, _, _, _) = try document(url) else { return XCTFail() }
        XCTAssertTrue(t.truncated)
        XCTAssertEqual(t.text.utf8.count, Limits.textShownBytesWhenHuge)
        XCTAssertEqual(PlainPreview.status(for: t, masked: nil), "UTF-8 · LF · 3.1 MB — Showing the first 2.1 MB of 3.1 MB")
    }

    // MARK: Views (smoke + golden PNG)

    @MainActor
    func render(_ url: URL, size: CGSize = CGSize(width: 600, height: 340), dark: Bool = false) async throws -> (NSView, Data) {
        var settings = SharedSettings()
        settings.theme = dark ? .dark : .light
        let view = try await PlainPreview.makeView(for: input(url, settings: settings))
        let png = try XCTUnwrap(Offscreen.png(of: view, size: size, appearance: NSAppearance(named: dark ? .darkAqua : .aqua)))
        return (view, png)
    }

    @MainActor
    func testTurkishTextGolden() async throws {
        let (view, png) = try await render(fixture("tr-cp1254.txt"))
        let doc = try XCTUnwrap(view as? PlainDocumentView)
        XCTAssertEqual(doc.statusLabel.stringValue, "Windows-1254 · LF · 115 bytes")
        XCTAssertEqual(doc.statusLabel.accessibilityIdentifier(), "dikiz.plain.status")
        XCTAssertEqual(doc.header.density, .compact)
        XCTAssertEqual(doc.header.frame.height, DikizStyle.Size.compactHeaderHeight, "one line")
        XCTAssertTrue(doc.documentString.contains("İĞÜŞÖÇ ığüşöç"))
        XCTAssertNil(Golden.checkImage(png, golden: golden("text-cp1254.png")))
    }

    @MainActor
    func testIgnoreFileGolden() async throws {
        let (_, png) = try await render(scratch.copy(fixture: "gitignore.fixture", as: ".gitignore"))
        XCTAssertNil(Golden.checkImage(png, golden: golden("gitignore.png")))
        let (_, darkPNG) = try await render(scratch.copy(fixture: "gitignore.fixture", as: ".gitignore"), dark: true)
        XCTAssertNil(Golden.checkImage(darkPNG, golden: golden("gitignore-dark.png")))
    }

    @MainActor
    func testBinaryGolden() async throws {
        let (view, png) = try await render(scratch.write("tool", SyntheticBinaries.machO()), size: CGSize(width: 760, height: 420))
        let doc = try XCTUnwrap(view as? PlainDocumentView)
        XCTAssertTrue(doc.documentString.hasPrefix("Mach-O 64-bit executable\n"))
        XCTAssertTrue(doc.documentString.contains("00000000  cf fa ed fe 0c 00 00 01"))
        XCTAssertNil(Golden.checkImage(png, golden: golden("macho-preview.png")))
    }

    /// Coloured text uses the Highlight grammar and theme (not golden: HighlightTests own
    /// the colours). Smoke: renders, has several colours, recolours for dark mode.
    @MainActor
    func testCodeColouredSmoke() async throws {
        for (name, url) in [("Dockerfile", fixture("Dockerfile")), ("Justfile", fixture("Justfile")), ("deploy", fixture("deploy")),
                            (".env", scratch.copy(fixture: "env.fixture", as: ".env"))] {
            let (view, png) = try await render(url)
            XCTAssertGreaterThan(png.count, 1000, name)
            let doc = try XCTUnwrap(view as? PlainDocumentView, name)
            let storage = try XCTUnwrap(doc.textView.textView.textStorage)
            var colours = Set<NSColor>()
            storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: storage.length)) { v, _, _ in
                if let c = v as? NSColor { colours.insert(c) }
            }
            XCTAssertGreaterThanOrEqual(colours.count, 2, name)
            let lightFirst = storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
            doc.appearance = NSAppearance(named: .darkAqua)
            doc.viewDidChangeEffectiveAppearance()
            let darkFirst = doc.textView.textView.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
            XCTAssertNotEqual(lightFirst, darkFirst, name)
        }
    }

    /// The text area as it is drawn now.
    @MainActor
    func page(_ doc: PlainDocumentView) throws -> Data {
        let view = doc.textView
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    /// Saturated pixels of a page: coloured code has many, grey-level text has none.
    @MainActor
    func colourfulPixels(_ doc: PlainDocumentView) throws -> Int {
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try page(doc)))
        var n = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: min(rep.pixelsWide, 800), by: 2) {
                if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.saturationComponent > 0.4, c.alphaComponent > 0.5 { n += 1 }
            }
        }
        return n
    }

    @MainActor
    func scrollToEnd(_ doc: PlainDocumentView, _ window: OffscreenWindow) {
        let textView = doc.textView.textView
        textView.scroll(NSPoint(x: 0, y: textView.frame.height - doc.textView.contentSize.height))
        window.display()
    }

    static let bigScript = "#!/bin/bash\n" + String(repeating: "if [ -f \"$HOME/x\" ]; then echo \"value\"; fi # comment\n", count: 6000)

    @MainActor
    func openBigScript(_ appearance: NSAppearance.Name) async throws -> (PlainDocumentView, OffscreenWindow) {
        let url = scratch.write("big-script", Data(Self.bigScript.utf8))
        let made = try await PlainPreview.makeView(for: input(url))
        let doc = try XCTUnwrap(made as? PlainDocumentView)
        return (doc, OffscreenWindow(doc, appearance: appearance))
    }

    /// Large coloured text: the head is coloured before the first content, the rest is drawn in
    /// colour once the background pass is done (string and scroll position unchanged), wherever the
    /// user has been in the meantime.
    @MainActor
    func testLargeScriptIsColouredInTheBackground() async throws {
        let (doc, window) = try await openBigScript(.aqua)
        defer { window.close() }
        // No await from here on: the background pass cannot hand over its colours yet.
        let textView = doc.textView.textView
        for _ in 0..<40 { // read on, page by page, past the coloured head
            textView.scroll(NSPoint(x: 0, y: textView.visibleRect.minY + 550))
            window.display()
        }
        let visited = textView.visibleRect.minY
        XCTAssertEqual(try colourfulPixels(doc), 0)
        scrollToEnd(doc, window)
        XCTAssertEqual(try colourfulPixels(doc), 0)
        let position = textView.visibleRect.origin
        await doc.colouringTask?.value
        window.display()
        XCTAssertGreaterThan(try colourfulPixels(doc), 200, "end")
        XCTAssertEqual(doc.documentString, Self.bigScript)
        XCTAssertEqual(textView.visibleRect.origin, position)
        for (place, y) in [("visited before", visited), ("visited before, above", visited - 1100), ("new", visited + 20_000), ("top", 0)] {
            textView.scroll(NSPoint(x: 0, y: y))
            window.display()
            XCTAssertGreaterThan(try colourfulPixels(doc), 200, place)
        }
        // A narrower window lays the text out again.
        window.window.setContentSize(CGSize(width: 300, height: 400))
        window.display()
        XCTAssertGreaterThan(try colourfulPixels(doc), 100, "resized")
    }

    /// A light/dark switch before or after the background pass ends in the colours of the new
    /// appearance, on the visible page and on pages seen earlier.
    @MainActor
    func testAppearanceSwitchOfLargeScript() async throws {
        let (reference, w1) = try await openBigScript(.darkAqua)
        await reference.colouringTask?.value
        w1.display()
        let darkTop = try page(reference)
        scrollToEnd(reference, w1)
        let darkEnd = try page(reference)
        func assertDark(_ doc: PlainDocumentView, _ window: OffscreenWindow, _ name: String) throws {
            XCTAssertLessThan(try XCTUnwrap(Golden.imageDifference(try page(doc), darkEnd)), 0.001, "\(name) end")
            doc.textView.textView.scroll(.zero)
            window.display()
            XCTAssertLessThan(try XCTUnwrap(Golden.imageDifference(try page(doc), darkTop)), 0.001, "\(name) top")
        }
        for switchFirst in [true, false] {
            let (doc, window) = try await openBigScript(.aqua)
            if switchFirst { window.window.appearance = NSAppearance(named: .darkAqua) }
            await doc.colouringTask?.value
            window.display()
            scrollToEnd(doc, window)
            if !switchFirst {
                XCTAssertGreaterThan(try XCTUnwrap(Golden.imageDifference(try page(doc), darkEnd)), 0.1, "light page")
                window.window.appearance = NSAppearance(named: .darkAqua)
                window.display()
            }
            try assertDark(doc, window, switchFirst ? "before the pass" : "after the pass")
            window.close()
        }
        w1.close()
    }

    /// A fixed theme wins over the appearance of the window (Quick Look follows the system).
    @MainActor
    func testFixedThemeSurvivesAttachingToTheOppositeAppearance() async throws {
        let files = [("Dockerfile", fixture("Dockerfile")), ("notes", fixture("notes")),
                     (".gitignore", scratch.copy(fixture: "gitignore.fixture", as: ".gitignore")),
                     ("blob", scratch.write("blob", SyntheticBinaries.blob(count: 3000))), ("id_rsa", fixture("id_rsa"))]
        for (theme, own, other) in [(SharedSettings.Theme.dark, NSAppearance.Name.darkAqua, NSAppearance.Name.aqua), (.light, .aqua, .darkAqua)] {
            var settings = SharedSettings()
            settings.theme = theme
            for (name, url) in files {
                let view = try await PlainPreview.makeView(for: input(url, settings: settings))
                let before = (view as? PlainDocumentView)?.textView.textView.textStorage.map(NSAttributedString.init(attributedString:))
                let window = OffscreenWindow(view, appearance: other)
                defer { window.close() }
                XCTAssertEqual(view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), own, name)
                XCTAssertEqual((view as? PlainDocumentView)?.textView.textView.textStorage.map(NSAttributedString.init(attributedString:)), before, name)
                // The page itself is drawn dark or light.
                let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: rep)
                let corner = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide - 30, y: rep.pixelsHigh - 30)?.usingColorSpace(.sRGB))
                XCTAssertEqual(corner.alphaComponent, 1, accuracy: 0.01, name)
                XCTAssertEqual(corner.brightnessComponent < 0.5, theme == .dark, name)
            }
        }
        // "System" follows the window.
        let view = try await PlainPreview.makeView(for: input(fixture("Dockerfile")))
        let window = OffscreenWindow(view, appearance: .darkAqua)
        defer { window.close() }
        XCTAssertNil(view.appearance)
        XCTAssertEqual(view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), .darkAqua)
    }

    /// Text wraps at the width of the view; the hex dump keeps its columns.
    @MainActor
    func testOnlyTheHexDumpIsUnwrapped() async throws {
        let long = String(repeating: "word ", count: 400)
        for (name, data, wraps) in [("prose", Data(long.utf8), true), ("blob", SyntheticBinaries.blob(count: 3000), false)] {
            let made = try await PlainPreview.makeView(for: input(scratch.write(name, data)))
            let doc = try XCTUnwrap(made as? PlainDocumentView)
            let window = OffscreenWindow(doc, size: CGSize(width: 400, height: 300))
            defer { window.close() }
            XCTAssertEqual(doc.textView.textView.frame.width <= doc.textView.contentSize.width, wraps, name)
            XCTAssertEqual(doc.textView.hasHorizontalScroller, !wraps, name)
        }
    }

    @MainActor
    func testEveryFixtureRendersOffscreen() async throws {
        let names = ["tr-cp1254.txt", "tr-iso8859-9.txt", "utf16le-nobom.txt", "crlf-notes.txt", "cp437.nfo",
                     "Dockerfile", "Justfile", "deploy", "notes", "LICENSE", "id_rsa"]
        for name in names {
            let (_, png) = try await render(fixture(name), size: CGSize(width: 320, height: 200))
            XCTAssertGreaterThan(png.count, 500, name)
        }
        for data in [SyntheticBinaries.elf(), SyntheticBinaries.pe(), SyntheticBinaries.universal(), SyntheticBinaries.javaClass()] {
            let (_, png) = try await render(scratch.write("bin-\(data.count)", data), size: CGSize(width: 320, height: 200))
            XCTAssertGreaterThan(png.count, 500)
        }
    }

    @MainActor
    func testTurkishUI() async throws {
        DisplayLanguage.override = .turkish
        let view = try await PlainPreview.makeView(for: input(scratch.write("blob", SyntheticBinaries.blob(count: 100_000))))
        let doc = try XCTUnwrap(view as? PlainDocumentView)
        XCTAssertEqual(doc.statusLabel.stringValue, "100 KB dosyanın ilk 66 KB kısmı gösteriliyor")
        XCTAssertTrue(doc.documentString.hasPrefix("İkili dosya\nBoyut"))
    }
}

final class PlainThumbnailTests: PlainTestCase {
    func thumb(_ url: URL, size: CGFloat = 256) throws -> ThumbnailDrawing? {
        try PlainThumbnails.drawing(for: ThumbnailInput(url: url, maximumSize: CGSize(width: size, height: size), scale: 2, contentType: "public.data"))
    }

    func testBinaryIsDeclinedForThumbnails() throws {
        let url = scratch.write("plain-bin", Data([0xCF, 0xFA, 0xED, 0xFE, 0, 0, 0, 0]))
        XCTAssertNil(try thumb(url))
        XCTAssertNil(try thumb(scratch.write("tool", SyntheticBinaries.machO())))
    }

    func testSecretsAndEmptyAreNotDrawn() throws {
        XCTAssertNil(try thumb(fixture("id_rsa")))
        XCTAssertNil(try thumb(scratch.write("key-notes", Data(PlainPreviewTests.fakeKey.utf8))))
        XCTAssertNil(try thumb(scratch.write(".ssh/work", Data("anything".utf8))))
        XCTAssertNil(try thumb(scratch.write("empty", Data())))
        XCTAssertNil(try thumb(scratch.write("blank", Data("\n\n   \n".utf8))))
        XCTAssertNil(try thumb(scratch.dir))
    }

    func testEnvThumbnailShowsKeysOnly() throws {
        let text = try XCTUnwrap(PlainThumbnails.thumbnailText(for: scratch.copy(fixture: "env.fixture", as: ".env")))
        XCTAssertEqual(text.text, "DATABASE_URL=••••••\nexport API_TOKEN=\"••••••\"\nMULTI='••••••'\nEMPTY=\nPORT = ••••••")
    }

    func testThumbnailGoldens() throws {
        for (name, file) in [("thumb-cp1254.png", "tr-cp1254.txt"), ("thumb-nfo.png", "cp437.nfo"), ("thumb-script.png", "deploy")] {
            let d = try XCTUnwrap(try thumb(fixture(file)), name)
            XCTAssertEqual(d.contextSize, CGSize(width: 197, height: 256))
            let png = try XCTUnwrap(ThumbnailCanvas.png(of: d, scale: 2), name)
            XCTAssertNil(Golden.checkImage(png, golden: golden(name)), name)
        }
        XCTAssertEqual(try thumb(fixture("deploy"))?.badge, "BASH")
        XCTAssertEqual(try thumb(fixture("cp437.nfo"))?.badge, "NFO")
        XCTAssertNil(try thumb(fixture("notes"))?.badge)
        XCTAssertEqual(PlainThumbnails.thumbnailText(for: fixture("tr-cp1254.txt"))?.encodingName, "Windows-1254")
    }
}
