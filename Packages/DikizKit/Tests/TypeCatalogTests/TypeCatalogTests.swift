import UniformTypeIdentifiers
import XCTest
@testable import TypeCatalog

final class DynUTITests: XCTestCase {
    /// The encoder must reproduce every dyn id measured on this Mac (>= 20 values).
    func testEncoderMatchesKnownValuesFromThisMac() throws {
        let text = try String(contentsOf: fixture("known-dyn.tsv"), encoding: .utf8)
        var checked = 0
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: "\t").map(String.init)
            guard parts.count == 2 else { continue }
            XCTAssertEqual(DynUTI.identifier(forFilenameExtension: parts[0]), parts[1], "extension .\(parts[0])")
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 20)
    }

    func testEncoderMatchesUTTypeForUndeclaredExtension() {
        // An extension nobody declares: the system answer must equal ours.
        let ext = "dikizundeclaredzz"
        XCTAssertEqual(UTType(filenameExtension: ext)?.identifier, DynUTI.identifier(forFilenameExtension: ext))
    }

    func testDecodeRoundTrip() {
        XCTAssertEqual(DynUTI.decode(DynUTI.identifier(forFilenameExtension: "gcode")), "?0=6:1=gcode")
    }

    func testGlob() {
        XCTAssertTrue(Glob.matches(".env.*", ".env.local"))
        XCTAssertFalse(Glob.matches(".env.*", ".env"))
        XCTAssertTrue(Glob.matches("*.tar.gz", "a.TAR.GZ"))
    }

    func testCatalogLookup() {
        XCTAssertEqual(Catalog.entry(forExtension: "swift")?.family, "code")
        XCTAssertEqual(Catalog.entry(forExtension: "md")?.family, "markdown")
        XCTAssertEqual(Catalog.entry(for: URL(fileURLWithPath: "/tmp/Dockerfile"))?.family, "code")
        XCTAssertFalse(Catalog.all.isEmpty)
    }
}
