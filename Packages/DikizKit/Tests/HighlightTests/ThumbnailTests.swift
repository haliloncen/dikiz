import AppKit
import Core
import RenderKit
import XCTest
@testable import Highlight

final class ThumbnailTests: XCTestCase {
    override func setUp() { L10n.turkish = false }

    private func drawing(_ url: URL) throws -> ThumbnailDrawing? {
        try CodeThumbnails.drawing(for: ThumbnailInput(url: url, maximumSize: CGSize(width: 256, height: 256), scale: 2, contentType: nil))
    }

    func testEveryFixtureHasThumbnail() throws {
        for name in allFixtures {
            let d = try XCTUnwrap(try drawing(fixture(name)), name)
            XCTAssertNotNil(ThumbnailCanvas.png(of: d, scale: 2), name)
        }
    }

    func testBadges() throws {
        XCTAssertEqual(try drawing(fixture("sample.py"))?.badge, "PY")
        XCTAssertNil(try drawing(fixture("Dockerfile"))?.badge)
        XCTAssertEqual(CodeThumbnails.badge(for: URL(fileURLWithPath: "/x/.env")), "ENV")
    }

    func testEnvThumbnailNeverShowsValues() throws {
        let text = try XCTUnwrap(try CodeThumbnails.thumbnailText(url: fixture("app.env")))
        XCTAssertFalse(text.contains("fake"))
        XCTAssertTrue(text.contains("DATABASE_URL=\"•••"))
    }

    func testWireGuardThumbnailNeverShowsKeys() throws {
        let text = try XCTUnwrap(try CodeThumbnails.thumbnailText(url: fixture("wg0.conf")))
        XCTAssertTrue(text.contains("PrivateKey = \u{2022}") && text.contains("PresharedKey = \u{2022}"), text)
        XCTAssertFalse(text.contains("ZmFr"), text) // "fak…" in base64
        XCTAssertTrue(text.contains("PublicKey = cHVibGlj"), text)
    }

    /// Cards and labels of the types that show a summary (plan type matrix).
    func testCardsAndLabels() throws {
        func card(_ name: String) throws -> ThumbnailCard { try XCTUnwrap(try ThumbnailCard.make(for: fixture(name)), name) }
        func heading(_ c: ThumbnailCard) -> String { c.heading.map(\.text).joined(separator: " ") }
        let scene = try card("main.tscn")
        XCTAssertEqual(heading(scene), "Main")
        XCTAssertEqual(scene.subtitle, "Node2D · 5 nodes")
        XCTAssertEqual(scene.rows.count, 4)
        let patch = try card("feature.patch")
        XCTAssertEqual(heading(patch), "+1 −2")
        XCTAssertEqual(patch.subtitle, "1 file")
        XCTAssertEqual(patch.rows.map(\.text), ["query.sql"])
        XCTAssertEqual(heading(try card("bundle.min.js.map")), "3 sources")
        let tex = try card("paper.tex")
        XCTAssertEqual(heading(tex), "A Synthetic Paper")
        XCTAssertEqual(tex.rows.map(\.text), ["Introduction", "Background", "Conclusion"])
        XCTAssertEqual(heading(try card("refs.bib")), "2 entries")
        XCTAssertNil(try ThumbnailCard.make(for: fixture("sample.swift")))

        func label(_ name: String) throws -> String? { try CodeThumbnails.page(url: fixture(name))?.label }
        XCTAssertEqual(try label("k8s.yaml"), "Service +1")
        XCTAssertNil(try label("compose.yaml"))
        XCTAssertEqual(try label("Cargo.lock"), "2 packages")
        XCTAssertEqual(try label("Gemfile.lock"), "4 packages")
        XCTAssertEqual(try label("package-lock.json"), "2 packages")
        XCTAssertEqual(try label("app.min.js"), "minified")
        XCTAssertNil(try label("sample.js"))
    }

    /// Files longer than what is read say so, and files without a summary fall back to their lines.
    func testPartialCountsAndFallback() throws {
        let dir = try tempDirectory()
        let node = "[node name=\"N\" type=\"Node2D\" parent=\".\"]\nposition = Vector2(1, 2)\n"
        let big = try write("[gd_scene format=3]\n[node name=\"Root\" type=\"Node3D\"]\n" + String(repeating: node, count: 2 * CodeThumbnails.summaryBytes / node.utf8.count), "big.tscn", in: dir)
        let card = try XCTUnwrap(try ThumbnailCard.make(for: big))
        XCTAssertTrue(card.subtitle.hasPrefix("Node3D · ") && card.subtitle.hasSuffix("+ nodes"), card.subtitle)
        let package = "[[package]]\nname = \"a\"\nversion = \"1.0.0\"\n\n"
        let lock = try write(String(repeating: package, count: 2 * CodeThumbnails.summaryBytes / package.utf8.count), "Cargo.lock", in: dir)
        XCTAssertTrue(try CodeThumbnails.page(url: lock)?.label?.hasSuffix("+ packages") == true)
        for (name, text) in [("a.tex", "Just text\n"), ("b.map", "not a map\n"), ("c.bib", "% empty\n"), ("d.diff", "nothing\n"), ("e.tscn", "broken\n")] {
            let url = try write(text, name, in: dir)
            XCTAssertNil(try ThumbnailCard.make(for: url), name)
            XCTAssertNotNil(try drawing(url), name)
        }
    }

    func testNoThumbnailForSecretsBinariesAndVideo() throws {
        let dir = try tempDirectory()
        let pem = try write("-----BEGIN PRIVATE KEY-----\nMIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678\n-----END PRIVATE KEY-----\n", "key.txt", in: dir)
        XCTAssertNil(try drawing(pem))
        let video = dir.appendingPathComponent("clip.ts")
        try syntheticTransportStream(packets: 10).write(to: video)
        XCTAssertNil(try drawing(video))
        let bin = dir.appendingPathComponent("a.js")
        try Data([0, 1, 2, 3, 0, 0, 0]).write(to: bin)
        XCTAssertNil(try drawing(bin))
    }

    func testGoldenThumbnails() throws {
        for name in ["sample.swift", "sample.json", "app.env", "server.out", "change.diff", "main.tscn", "paper.tex", "refs.bib",
                     "bundle.min.js.map", "k8s.yaml", "Cargo.lock", "app.min.js", "wg0.conf"] {
            let d = try XCTUnwrap(try drawing(fixture(name)), name)
            let png = try XCTUnwrap(ThumbnailCanvas.png(of: d, scale: 2), name)
            if let diff = Golden.checkImage(png, golden: goldenURL("thumb-\(name).png")) { XCTFail("\(name): \(diff)") }
        }
    }
}
