import AppKit
import Core
import RenderKit
import XCTest
@testable import Highlight

final class HighlightTests: XCTestCase {
    func testLanguageDetection() {
        XCTAssertEqual(CodeHighlighter.languageID(forPath: "a.swift"), "swift")
    }

    func testColouringProducesSeveralColours() {
        let s = CodeHighlighter.attributed("let x = \"hi\" // comment\n", path: "a.swift")
        var colours = Set<String>()
        s.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: s.length)) { v, _, _ in
            if let c = v as? NSColor { colours.insert(c.description) }
        }
        XCTAssertGreaterThan(colours.count, 1)
    }

    func testTextThumbnailForSwiftFixture() throws {
        let input = ThumbnailInput(url: fixture("sample.swift"), maximumSize: CGSize(width: 256, height: 256), scale: 2, contentType: nil)
        let drawing = try XCTUnwrap(try CodeThumbnails.drawing(for: input))
        XCTAssertEqual(drawing.badge, "SWIFT")
        XCTAssertNotNil(ThumbnailCanvas.png(of: drawing, scale: 2))
    }

    /// Budget: text thumbnail warm p95 <= 50 ms. Median of 7 warm runs must stay under it.
    func testTextThumbnailWarmBudget() throws {
        let input = ThumbnailInput(url: fixture("sample.swift"), maximumSize: CGSize(width: 256, height: 256), scale: 2, contentType: nil)
        _ = try CodeThumbnails.drawing(for: input).flatMap { ThumbnailCanvas.png(of: $0, scale: 2) }
        var times: [Double] = []
        for _ in 0..<7 {
            let t0 = Date()
            _ = try CodeThumbnails.drawing(for: input).flatMap { ThumbnailCanvas.png(of: $0, scale: 2) }
            times.append(Date().timeIntervalSince(t0) * 1000)
        }
        XCTAssertLessThan(times.sorted()[3], 50, "median \(times.sorted()[3]) ms")
    }

    @MainActor
    func testCodePreviewShowsText() async throws {
        let input = PreviewInput(url: fixture("sample.swift"), contentType: "public.swift-source", catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings())
        let view = try await CodePreview.makeView(for: input)
        let text = (view as? CodePreviewView)?.textView.string ?? ""
        XCTAssertTrue(text.contains("struct Sample"))
    }
}
