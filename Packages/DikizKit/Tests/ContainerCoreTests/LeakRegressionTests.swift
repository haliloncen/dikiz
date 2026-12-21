import Foundation
import SecretSniff
import XCTest
@testable import ContainerCore

/// Holistic review 2026-12-19: archive entries were scanned for 16 KB but shown up to 2 MB.
/// Synthetic keys only.
final class ArchiveLeakRegressionTests: LaneTestCase {
    static let body = "MIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678"
    static let key = "-----BEGIN RSA " + "PRIVATE KEY-----\n\(body)\n\(body)\n-----END RSA " + "PRIVATE KEY-----\n"

    private func content(_ data: Data, _ archive: String) throws -> EntryContent {
        let doc = try ArchiveInspector.open(data: data, name: archive, depth: 0)
        return doc.content(for: try XCTUnwrap(doc.listing.items.first))
    }

    func testKeyPastTheFirstSixteenKilobytes() throws {
        let filler = String(repeating: "INSERT INTO t VALUES (1, 'filler row for the test');\n", count: 120_000 / 52)
        let text = Data((filler + Self.key + "SELECT 1;\n").utf8)
        guard case .secret = try content(try Make.gzip(text, name: "dump.sql"), "dump.sql.gz") else { return XCTFail("gz entry shows the key") }
        guard case .secret = try content(Make.zip([.init(name: "notes/dump.sql", data: text)]), "a.zip") else { return XCTFail("zip entry shows the key") }
        guard case .secret = try content(Make.tar([("zw.py", Data((String(repeating: "x = 1\n", count: 170_000) + Self.key).utf8))]), "a.tar") else {
            return XCTFail("tar entry shows the key")
        }
        // Without the key the text is shown.
        guard case .text = try content(try Make.gzip(Data(filler.utf8), name: "dump.sql"), "dump.sql.gz") else { return XCTFail("clean entry") }
    }
}
