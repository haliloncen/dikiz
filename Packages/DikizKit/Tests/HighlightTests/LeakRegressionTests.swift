import Core
import Foundation
import RenderKit
import TextCore
import XCTest
@testable import Highlight

/// Holistic review 2026-12-19: the code preview and the text thumbnail scanned the first 2 MB
/// but showed the tail of logs and whole files up to 8 MB. Synthetic keys only.
final class LeakRegressionTests: XCTestCase {
    static let body = "MIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678"
    static let key = "-----BEGIN RSA " + "PRIVATE KEY-----\n\(body)\n\(body)\n-----END RSA " + "PRIVATE KEY-----\n"
    static let line = "2026-12-19 09:00:00 INFO worker processed item 123456 in 12 ms\n"

    func lines(_ bytes: Int) -> String { String(repeating: Self.line, count: bytes / Self.line.utf8.count + 1) }

    func thumbnail(_ url: URL) throws -> ThumbnailDrawing? {
        try CodeThumbnails.drawing(for: ThumbnailInput(url: url, maximumSize: CGSize(width: 256, height: 256), scale: 2, contentType: nil))
    }

    func testKeyAtTheEndOfABigLogIsNeverShown() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        for ext in ["log", "out", "err"] {
            // 3 MB: the preview shows the last 2 MB, the thumbnail the last 64 KB.
            let url = try write(lines(3 * 1024 * 1024) + Self.key + lines(3_000), "tail.\(ext)", in: dir)
            guard case .secret = try CodeDocument.load(url: url) else { return XCTFail("preview of .\(ext) shows the key") }
            XCTAssertNil(try thumbnail(url), "thumbnail of .\(ext) draws the key")
            XCTAssertNil(try CodeThumbnails.page(url: url), ".\(ext)")
        }
    }

    func testKeyPastTwoMegabytesInAMidSizeFile() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        // 2-8 MB files are read whole; the key sits at about 3.4 MB.
        let json = "{\"items\": [\n" + String(repeating: "  {\"id\": 1234567, \"name\": \"item\"},\n", count: 3_400_000 / 37)
            + "  {\"note\": \"" + Self.key.replacingOccurrences(of: "\n", with: "\\n") + "\"}\n]}\n"
        let url = try write(json, "mid.json", in: dir)
        guard case .secret = try CodeDocument.load(url: url) else { return XCTFail("mid.json shows the key") }
        let py = try write(String(repeating: "x = 1  # filler line for the test\n", count: 2_300_000 / 35) + "KEY = \"\"\"\n" + Self.key + "\"\"\"\n", "zw.py", in: dir)
        guard case .secret = try CodeDocument.load(url: py) else { return XCTFail("zw.py shows the key") }
        // Clean files of the same size still open.
        let clean = try write(lines(3 * 1024 * 1024), "clean.log", in: dir)
        guard case .document = try CodeDocument.load(url: clean) else { return XCTFail("clean log") }
    }

    func testLogThumbnailShowsTheVeryLastLines() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var text = ""
        for i in 1...5_000 { text += "line \(i) of the log\n" }
        let url = try write(text, "app.log", in: dir)
        let page = try XCTUnwrap(try CodeThumbnails.page(url: url))
        XCTAssertTrue(page.fromEnd)
        XCTAssertTrue(page.text.hasSuffix("line 5000 of the log"), String(page.text.suffix(80)))
        // What the page fits ends with the last line too.
        let capacity = ThumbnailCanvas.textLineCapacity(size: ThumbnailCanvas.pageSize(fitting: CGSize(width: 256, height: 256)))
        XCTAssertGreaterThan(capacity, 10)
        XCTAssertLessThan(capacity, Limits.thumbnailTextLines)
    }

    func testKubernetesSecretValuesAreMaskedInPreviewAndThumbnail() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let value = "synthetic-value-0001"
        let yaml = "apiVersion: v1\nkind: Secret\nmetadata:\n  name: db\ntype: Opaque\ndata:\n  password: \(value)\nstringData:\n  user: \(value)\n"
        let url = try write(yaml, "db.yaml", in: dir)
        guard case .document(let doc) = try CodeDocument.load(url: url) else { return XCTFail("document") }
        XCTAssertFalse(doc.text.contains(value))
        XCTAssertTrue(doc.valuesMasked && doc.hasMaskableValues)
        XCTAssertTrue(doc.text.contains("password:"))
        // The reveal control shows them again.
        let revealed = CodeDocument.prepare(decoded: try XCTUnwrap(doc.source), fileName: "db.yaml", maskEnvValues: false, maskVPNKeys: false)
        XCTAssertTrue(revealed.text.contains(value))
        let page = try XCTUnwrap(try CodeThumbnails.page(url: url))
        XCTAssertFalse(page.text.contains(value))
        // A file named like a secrets file: every value.
        let secrets = try write("db:\n  host: \(value)\n", "secrets.yaml", in: dir)
        XCTAssertFalse(try XCTUnwrap(try CodeThumbnails.page(url: secrets)).text.contains(value))
        // credentials.json: the client secret.
        let creds = try write("{\"installed\": {\"client_id\": \"1.apps\", \"client_secret\": \"\(value)\"}}\n", "credentials.json", in: dir)
        guard case .document(let c) = try CodeDocument.load(url: creds) else { return XCTFail("credentials") }
        XCTAssertFalse(c.text.contains(value))
    }
}
