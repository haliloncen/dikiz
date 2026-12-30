import Foundation
import XCTest
@testable import MarkdownCore

/// Holistic review 2026-12-19: notebooks, MHTML and feeds read far past the 2 MB the secret
/// check saw, and MHTML parts may be base64 or quoted-printable. Synthetic keys only.
final class MarkdownLeakRegressionTests: XCTestCase {
    static let body = "MIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678"
    static let key = "-----BEGIN RSA " + "PRIVATE KEY-----\n\(body)\n\(body)\n-----END RSA " + "PRIVATE KEY-----\n"

    func testNotebookWithKeyAfterLargeMetadata() throws {
        let pad = String(repeating: "A", count: 2_400_000)
        let source = Self.key.split(separator: "\n").map { "\"\($0)\\n\"" }.joined(separator: ", ")
        let nb = "{\"metadata\": {\"blob\": \"\(pad)\"}, \"nbformat\": 4, \"nbformat_minor\": 5, \"cells\": [{\"cell_type\": \"code\", \"metadata\": {}, \"source\": [\(source)], \"outputs\": [], \"execution_count\": 1}]}"
        let page = DocumentRenderer.page(data: Data(nb.utf8), kind: .notebook, fileName: "nb.ipynb")
        XCTAssertTrue(page.isSecret)
        XCTAssertFalse(page.html.contains("MIIfake"))
        let clean = DocumentRenderer.page(data: Data(nb.replacingOccurrences(of: "PRIVATE KEY", with: "PUBLIC NOTE").utf8), kind: .notebook, fileName: "nb.ipynb")
        XCTAssertFalse(clean.isSecret)
        // The thumbnail declines by throwing: no fallback may draw the notebook's JSON either.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nb-\(UUID().uuidString).ipynb")
        try Data(nb.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try MarkdownThumbnails.blocks(for: url, kind: .notebook))
    }

    func mhtml(_ html: Data, encoding: String) -> Data {
        var s = "From: <Saved by test>\r\nSubject: t\r\nMIME-Version: 1.0\r\nContent-Type: multipart/related; type=\"text/html\"; boundary=\"B\"\r\n\r\n--B\r\nContent-Type: text/html; charset=\"utf-8\"\r\nContent-Transfer-Encoding: \(encoding)\r\nContent-Location: https://example.com/\r\n\r\n"
        s += String(decoding: html, as: UTF8.self)
        s += "\r\n--B--\r\n"
        return Data(s.utf8)
    }

    /// The headers of a part end with the part, also without an empty line.
    func testMHTMLHeadersStayInTheirPart() throws {
        let text = "MIME-Version: 1.0\nContent-Type: multipart/related; boundary=b\n\n--b\nX-One: 1\n--b\r\nX-Two: 2\r\n\r\n--b\nContent-Type: text/html\n\n<p>text</p>\n--b--\n"
        let archive = try XCTUnwrap(MHTMLArchive.parse(Data(text.utf8)))
        XCTAssertEqual(archive.parts.map(\.headers), [["x-one": "1"], ["x-two": "2"], ["content-type": "text/html"]])
        XCTAssertEqual(archive.parts.map { String(decoding: $0.body, as: UTF8.self) }, ["", "", "<p>text</p>"])
        XCTAssertEqual(archive.rootIndex, 2)
    }

    func testMHTMLBase64AndQuotedPrintableParts() throws {
        let html = "<html><body><pre>\(Self.key)</pre></body></html>"
        let b64 = Data(html.utf8).base64EncodedData(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        let page = DocumentRenderer.page(data: mhtml(b64, encoding: "base64"), kind: .mhtml, fileName: "a.mhtml")
        XCTAssertTrue(page.isSecret)
        XCTAssertFalse(page.html.contains("MIIfake"))
        // quoted-printable: line breaks written as =0A, '=' as =3D.
        let qp = html.replacingOccurrences(of: "=", with: "=3D").replacingOccurrences(of: "\n", with: "=0A=\r\n")
        XCTAssertTrue(DocumentRenderer.page(data: mhtml(Data(qp.utf8), encoding: "quoted-printable"), kind: .mhtml, fileName: "a.mhtml").isSecret)
        XCTAssertNil(MarkdownThumbnails.mhtmlBlocks(mhtml(b64, encoding: "base64"), fileName: "a.mhtml"))
        // A clean archive still renders.
        let clean = Data("<html><body><p>Hello</p></body></html>".utf8).base64EncodedData()
        XCTAssertFalse(DocumentRenderer.page(data: mhtml(clean, encoding: "base64"), kind: .mhtml, fileName: "a.mhtml").isSecret)
    }

    func testMHTMLKeyAfterALargeImagePart() throws {
        var s = "MIME-Version: 1.0\r\nContent-Type: multipart/related; type=\"text/html\"; boundary=\"B\"\r\n\r\n"
        s += "--B\r\nContent-Type: image/png\r\nContent-Transfer-Encoding: base64\r\n\r\n" + String(repeating: "iVBORw0KGgo", count: 220_000) + "\r\n"
        s += "--B\r\nContent-Type: text/html\r\n\r\n<pre>\(Self.key)</pre>\r\n--B--\r\n"
        XCTAssertTrue(DocumentRenderer.page(data: Data(s.utf8), kind: .mhtml, fileName: "mh.mhtml").isSecret)
    }

    /// Owner rule 2026-12-19 (masking has no exceptions): tokens and URL passwords in a document,
    /// code blocks included, are hidden in the page and in the thumbnail (TextMasking).
    func testCredentialsInDocumentsAreMasked() throws {
        let md = """
        # Deploy

        Connect with `postgres://ops:FAKEmdURLPASS0001@db.example.invalid/app`.

        ```sh
        export GITHUB_TOKEN=ghp_FAKEmdTOKEN0000000000000000000000001
        ```

        Docs: https://example.invalid/docs
        """
        let page = DocumentRenderer.page(text: md, kind: .markdown, fileName: "README.md")
        let blocks = String(describing: MarkdownThumbnails.textBlocks(md, kind: .markdown) ?? [])
        for shown in [page.html, blocks] {
            XCTAssertFalse(shown.contains("FAKEmdURLPASS0001"))
            XCTAssertFalse(shown.contains("FAKEmdTOKEN"))
            XCTAssertTrue(shown.contains("example.invalid/docs"))
        }
        let cell = "{\"cell_type\": \"code\", \"metadata\": {}, \"source\": [\"client = Client(token=\\\"ghp_FAKEnbTOKEN0000000000000000000000002\\\")\"], "
            + "\"outputs\": [{\"output_type\": \"stream\", \"name\": \"stdout\", \"text\": [\"API_KEY=FAKEnbOUTPUT0003\\n\"]}], \"execution_count\": 1}"
        let nb = Data("{\"metadata\": {}, \"nbformat\": 4, \"nbformat_minor\": 5, \"cells\": [\(cell)]}".utf8)
        let nbPage = DocumentRenderer.page(data: nb, kind: .notebook, fileName: "nb.ipynb")
        XCTAssertFalse(nbPage.isSecret)
        let nbBlocks = String(describing: MarkdownThumbnails.notebookBlocks(nb) ?? [])
        for shown in [nbPage.html, nbBlocks] {
            XCTAssertFalse(shown.contains("FAKEnbTOKEN"), shown)
            XCTAssertFalse(shown.contains("FAKEnbOUTPUT0003"), shown)
        }
        XCTAssertTrue(nbPage.html.contains("Client"), nbPage.html)
    }

    /// Review 2026-12-19, second round: personal notes. Front matter (and its table), fenced code
    /// by language, `Password:` prose and table cells are masked in the page and the thumbnail;
    /// notebook markdown cells get the same rules, code cells the source-code rules.
    func testNotesKeepNoSecrets() throws {
        let md = """
        ---
        title: Server notes
        api_key: FAKEmdFRONT0001
        ---
        # Server notes

        Password: FAKEmdPROSE0002
        Key: press Enter to continue

        ```bash
        export OPENAI_API_KEY=FAKEmdBASH0003
        curl -H "Authorization: Bearer FAKEmdCURL0004" https://api.example.invalid
        mysql -uroot -pFAKEmdMYSQL0005 app
        ```

        | Service | User | Password |
        |---------|------|----------|
        | db      | ada  | FAKEmdTABLE0006 |

        Docs: https://example.invalid/docs
        """
        let page = DocumentRenderer.page(text: md, kind: .markdown, fileName: "notes.md")
        let blocks = String(describing: MarkdownThumbnails.textBlocks(md, kind: .markdown) ?? [])
        for shown in [page.html, blocks] {
            XCTAssertFalse(shown.contains("FAKE"), shown)
            XCTAssertTrue(shown.contains("example.invalid/docs"), shown)
            XCTAssertTrue(shown.contains("press Enter to continue"), shown)
        }
        XCTAssertTrue(page.html.contains("Server notes"), page.html)

        func cell(_ type: String, _ source: String) -> String {
            let lines = source.split(separator: "\n", omittingEmptySubsequences: false).map { "\"\($0.replacingOccurrences(of: "\"", with: "\\\""))\\n\"" }
            return "{\"cell_type\": \"\(type)\", \"metadata\": {}, \"source\": [\(lines.joined(separator: ", "))]"
                + (type == "code" ? ", \"outputs\": [], \"execution_count\": 1}" : "}")
        }
        let cells = [cell("markdown", "Password: FAKEnbMD0001\n\n| name | password |\n|---|---|\n| db | FAKEnbMD0002 |"),
                     cell("code", "os.environ[\"OPENAI_API_KEY\"] = \"FAKEnbCODE0003\"\nprint(\"ready\")")]
        let nb = Data("{\"metadata\": {}, \"nbformat\": 4, \"nbformat_minor\": 5, \"cells\": [\(cells.joined(separator: ", "))]}".utf8)
        let nbPage = DocumentRenderer.page(data: nb, kind: .notebook, fileName: "nb.ipynb")
        XCTAssertFalse(nbPage.isSecret)
        let nbBlocks = String(describing: MarkdownThumbnails.notebookBlocks(nb) ?? [])
        for shown in [nbPage.html, nbBlocks] {
            XCTAssertFalse(shown.contains("FAKE"), shown)
        }
        XCTAssertTrue(nbPage.html.contains("ready"), nbPage.html)
    }
}
