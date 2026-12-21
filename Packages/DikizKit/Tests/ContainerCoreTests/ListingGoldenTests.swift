import RenderKit
import XCTest
@testable import ContainerCore

/// Full dump (format, warnings, summary card, entries, inner previews) of every fixture.
final class ListingGoldenTests: LaneTestCase {
    func testListingsMatchGoldens() throws {
        let fixtures = allFixtures()
        XCTAssertGreaterThan(fixtures.count, 50)
        for url in fixtures {
            let dump = Dump.describe(try ArchiveInspector.open(url: url)) + "\n"
            if let diff = Golden.checkText(dump, golden: golden("\(url.lastPathComponent).txt")) {
                XCTFail("\(url.lastPathComponent): \(diff)")
            }
        }
    }
}
