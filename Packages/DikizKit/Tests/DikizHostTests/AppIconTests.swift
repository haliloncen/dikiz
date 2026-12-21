import AppKit
import RenderKit
import XCTest
@testable import DikizHost

final class AppIconTests: XCTestCase {
    static let iconSet = SourceTree.repoRoot.appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset")

    /// The committed 1024 px icon is what the code draws (golden; regenerate with
    /// `swift run dikiz-host-tool icon` or DIKIZ_UPDATE_GOLDEN=1).
    func testCommittedIconMatchesDrawing() throws {
        let png = try XCTUnwrap(AppIconArt.png(pixels: 1024))
        XCTAssertNil(Golden.checkImage(png, golden: Self.iconSet.appendingPathComponent("icon_512x512@2x.png"), tolerance: 0.005))
        let small = try XCTUnwrap(AppIconArt.png(pixels: 32))
        XCTAssertNil(Golden.checkImage(small, golden: Self.iconSet.appendingPathComponent("icon_32x32.png"), tolerance: 0.01))
    }

    func testAssetCatalogIsComplete() throws {
        let contents = try String(contentsOf: Self.iconSet.appendingPathComponent("Contents.json"), encoding: .utf8)
        XCTAssertEqual(contents, AppIconArt.contentsJSON())
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contents.utf8)) as? [String: Any])
        XCTAssertEqual((json["images"] as? [[String: Any]])?.count, 10)
        for slot in AppIconArt.slots {
            let rep = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: Self.iconSet.appendingPathComponent(slot.name))), slot.name)
            XCTAssertEqual(rep.pixelsWide, slot.pixels, slot.name)
            XCTAssertEqual(rep.pixelsHigh, slot.pixels, slot.name)
            XCTAssertTrue(rep.hasAlpha, slot.name)
        }
    }

    /// macOS 26 grid: transparent margin, opaque 824-point tile with smoothed corners.
    func testShapeFollowsTheGrid() throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(AppIconArt.png(pixels: 1024))))
        func alpha(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? -1 }
        XCTAssertEqual(alpha(4, 4), 0)                 // canvas corner
        XCTAssertEqual(alpha(60, 512), 0)              // left margin
        XCTAssertEqual(alpha(512, 1000), 0)            // bottom margin (image rows top-down)
        XCTAssertEqual(alpha(110, 512), 1, accuracy: 0.01)   // inside the tile edge
        XCTAssertEqual(alpha(512, 512), 1, accuracy: 0.01)
        XCTAssertEqual(alpha(104, 104), 0)             // the rounded corner is cut away
        let path = AppIconArt.smoothRoundedRect(CGRect(x: 100, y: 100, width: 824, height: 824), radius: 185.4, smoothing: 0.6)
        XCTAssertEqual(path.boundingBoxOfPath.minX, 100, accuracy: 0.5)
        XCTAssertEqual(path.boundingBoxOfPath.maxY, 924, accuracy: 0.5)
        XCTAssertTrue(path.contains(CGPoint(x: 512, y: 512)))
        XCTAssertFalse(path.contains(CGPoint(x: 103, y: 103)))
        // Smoothing reaches further along the edge than a circular corner of the same radius.
        XCTAssertFalse(path.contains(CGPoint(x: 100.5, y: 924 - 200)))
        XCTAssertTrue(path.contains(CGPoint(x: 101.5, y: 512)))
    }

    func testRendersAtAnySizeAndRejectsNonsense() {
        XCTAssertNil(AppIconArt.png(pixels: 0))
        XCTAssertNil(AppIconArt.png(pixels: 100_000))
        for px in [1, 7, 16, 33, 128] { XCTAssertNotNil(AppIconArt.png(pixels: px), "\(px)") }
        let ms = medianMs(runs: 5) { _ = AppIconArt.png(pixels: 1024) }
        print("icon 1024 px render median \(String(format: "%.1f", ms)) ms")
    }
}
