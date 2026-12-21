import AppKit
import Compression
import Core
import RenderKit
import XCTest
@testable import DiagramKit

/// Holistic review 2026-12-19: draw.io values decode `&#10;` into line breaks and compressed
/// pages are deflated, so a raw-byte scan missed a key the diagram then drew. Synthetic keys only.
final class DiagramLeakRegressionTests: XCTestCase {
    static let body = "MIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678"
    static let keyEntities = "-----BEGIN RSA " + "PRIVATE KEY-----&#10;\(body)&#10;\(body)&#10;-----END RSA " + "PRIVATE KEY-----"

    func model(_ value: String) -> String {
        "<mxGraphModel><root><mxCell id=\"0\"/><mxCell id=\"1\" parent=\"0\"/><mxCell id=\"2\" value=\"\(value)\" style=\"rounded=0;html=0;\" vertex=\"1\" parent=\"1\"><mxGeometry x=\"10\" y=\"10\" width=\"300\" height=\"120\" as=\"geometry\"/></mxCell></root></mxGraphModel>"
    }

    func deflateRaw(_ data: Data) -> Data {
        var out = Data(count: data.count + 1024)
        let n = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, data.count + 1024,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return out.prefix(n)
    }

    func write(_ text: String, _ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("diagramleak-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    @MainActor
    func testKeyInADrawIOValueIsNotDrawn() async throws {
        let plain = "<mxfile><diagram name=\"Page-1\">\(model(Self.keyEntities))</diagram></mxfile>"
        let encoded = model(Self.keyEntities).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let packed = "<mxfile><diagram name=\"Page-1\">\(deflateRaw(Data(encoded.utf8)).base64EncodedString())</diagram></mxfile>"
        for (name, text) in [("key.drawio", plain), ("packed.drawio", packed)] {
            let url = try write(text, name)
            let pages = try DrawIO.pages(from: Data(text.utf8))
            XCTAssertTrue(pages[0].scene.shownText.contains("MIIfake"), "\(name): the parser decodes the value")
            XCTAssertTrue(DiagramPreview.isSecret(pages[0].scene, url: url), name)
            XCTAssertNil(try DiagramThumbnails.drawing(for: ThumbnailInput(url: url, maximumSize: CGSize(width: 128, height: 128), scale: 1, contentType: nil)), name)
            let view = try await DiagramPreview.makeView(for: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings()))
            XCTAssertTrue(view is CardView, name)
        }
        // An ordinary diagram still draws.
        let ok = try write("<mxfile><diagram name=\"P\">\(model("Web server"))</diagram></mxfile>", "ok.drawio")
        XCTAssertNotNil(try DiagramThumbnails.drawing(for: ThumbnailInput(url: ok, maximumSize: CGSize(width: 128, height: 128), scale: 1, contentType: nil)))
    }

    /// Review 2026-12-19 (build 5): the Graphviz Source tab, the source shown when a drawing fails and
    /// draw.io page names (the cluster's page buttons and pull-down) showed tokens and URL passwords as
    /// written; only key files were hidden. The labels a scene draws are masked as well.
    @MainActor
    func testTokensAndURLPasswordsAreMasked() async throws {
        let token = "ghp_" + "FAKEdiagramToken0123456789abcdefAB"
        func parts(_ v: NSView) -> [NSView] { v.subviews.flatMap { [$0] + parts($0) } }
        func preview(_ url: URL) async throws -> NSView {
            try await DiagramPreview.makeView(for: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings()))
        }
        func assertHidden(_ shown: String, _ secrets: [String], file: StaticString = #filePath, line: UInt = #line) {
            for s in secrets { XCTAssertFalse(shown.contains(s), "\(s) shown in\n\(shown)", file: file, line: line) }
        }

        // Graphviz: the drawing and the Source view.
        let dot = "digraph G {\n  a [label=\"https://u:FAKEgvPass0001@x.example.invalid\"];\n  b [label=\"api_key=FAKEgvKey0001\"];\n  c [label=\"\(token)\"];\n  a -> b -> c;\n}\n"
        let gvView = try await preview(try write(dot, "leak.gv"))
        let doc = try XCTUnwrap(gvView as? DiagramDocumentView)
        doc.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        doc.layoutSubtreeIfNeeded()
        let drawn = try XCTUnwrap(doc.contentView as? SceneCanvas).sceneView.scene.shownText
        doc.select(1)
        let source = try XCTUnwrap(doc.contentView as? MonospacedTextView).textView.string
        XCTAssertTrue(source.contains("digraph G") && drawn.contains("x.example.invalid"), "the rest stays readable")
        assertHidden(drawn, ["FAKEgvPass0001", "FAKEgvKey0001", "FAKEdiagramToken"])
        assertHidden(source, ["FAKEgvPass0001", "FAKEgvKey0001", "FAKEdiagramToken"])
        let scene = try XCTUnwrap(Graphviz.render(dot, deadline: Date().addingTimeInterval(5)).scene)
        XCTAssertTrue(scene.shownText.contains("FAKEgvPass0001"), "the parser keeps the text; masking is the view's step")
        assertHidden(scene.maskingTexts().shownText, ["FAKEgvPass0001", "FAKEgvKey0001", "FAKEdiagramToken"])
        XCTAssertNotNil(try DiagramThumbnails.drawing(for: ThumbnailInput(url: try write(dot, "thumb.gv"), maximumSize: CGSize(width: 128, height: 128), scale: 1, contentType: nil)))

        // draw.io page names in the glass cluster: buttons (title and label) and the pull-down.
        let names = ["token \(token)", "see https://u:FAKEpagePass01@x.example.invalid"]
        let pages = names.enumerated().map { "<diagram name=\"\($0.element)\">\(model("Box \($0.offset)"))</diagram>" }.joined()
        let drawioView = try await preview(try write("<mxfile>\(pages)</mxfile>", "pages.drawio"))
        let drawing = try XCTUnwrap(drawioView as? DiagramDocumentView)
        drawing.frame = NSRect(x: 0, y: 0, width: 360, height: 600) // narrow: the pull-down is made as well
        drawing.layoutSubtreeIfNeeded()
        let buttons = parts(drawing).compactMap { $0 as? ClusterButton }
        XCTAssertEqual(buttons.count, 2)
        let pull = try XCTUnwrap(drawing.pullDown)
        let shownNames = (buttons.flatMap { [$0.title, $0.label] } + pull.items).joined(separator: "\n")
        XCTAssertTrue(shownNames.contains("x.example.invalid"), shownNames)
        assertHidden(shownNames, ["FAKEdiagramToken", "FAKEpagePass01"])

        // An Excalidraw file that cannot be drawn shows its source instead.
        let broken = try write("{\"type\": \"excalidraw\", \"password\": \"FAKEexPass0001\", \"note\": \"\(token)\", \"elements\": [", "broken.excalidraw")
        let failed = try await preview(broken)
        let text = try XCTUnwrap(parts(failed).compactMap { $0 as? MonospacedTextView }.first).textView.string
        XCTAssertTrue(text.contains("excalidraw"), text)
        assertHidden(text, ["FAKEexPass0001", "FAKEdiagramToken"])
    }
}
