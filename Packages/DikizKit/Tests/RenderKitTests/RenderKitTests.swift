import AppKit
import XCTest
@testable import RenderKit

final class RenderKitTests: XCTestCase {
    func testPageSizeFits() {
        let s = ThumbnailCanvas.pageSize(fitting: CGSize(width: 256, height: 256))
        XCTAssertLessThanOrEqual(s.width, 256)
        XCTAssertEqual(s.height, 256)
    }

    func testTextThumbnailDrawsLines() throws {
        let size = CGSize(width: 197, height: 256)
        let drawing = ThumbnailDrawing(contextSize: size) { ctx in
            ThumbnailCanvas.drawPage(in: ctx, size: size)
            return ThumbnailCanvas.drawTextLines("line 1\nline 2\nline 3", in: ctx, size: size) == 3
        }
        let png = try XCTUnwrap(ThumbnailCanvas.png(of: drawing, scale: 2))
        XCTAssertGreaterThan(png.count, 500)
    }

    @MainActor
    func testStubCardRendersOffscreen() throws {
        let view = CardView.stub(family: "Code", fileName: "a.swift", uti: "public.swift-source")
        let png = try XCTUnwrap(Offscreen.png(of: view, size: CGSize(width: 400, height: 200)))
        XCTAssertGreaterThan(png.count, 1000)
    }
}

final class WebPageTests: XCTestCase {
    @MainActor
    func testRuleListCompilesAndCSPIsStrict() async throws {
        for blobs in [true, false] {
            let list = await WebPage.ruleList(allowingBlobs: blobs)
            XCTAssertNotNil(list, "WebKit refuses the block list")
        }
        let config = await WebPage.configuration()
        XCTAssertFalse(config.websiteDataStore.isPersistent)
        XCTAssertTrue(WebPage.csp.hasPrefix("default-src 'none'"))
    }
}
