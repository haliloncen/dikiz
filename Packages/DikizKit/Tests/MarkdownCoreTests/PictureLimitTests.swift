import AppKit
import XCTest
@testable import MarkdownCore

/// Pictures are measured by their header before they are decoded.
final class PictureLimitTests: XCTestCase {
    /// The header of an animated PNG of 24,000 × 24,000 pixels (85 bytes, no pixel data).
    static let large = "iVBORw0KGgoAAAANSUhEUgAAXcAAAF3ACAIAAAAsluMEAAAACGFjVEwAAAABAAAAALQt6aAAAAAISURBVHicAwAAAAABSAaJ0gAAAABJRU5ErkJggg=="

    /// ImageIO wants a thousandth of the pixel data (macOS 27.0 is stricter than 27.3), so there is padding.
    private let largePicture = Data(base64Encoded: PictureLimitTests.large)! + Data(count: 24_000 * 24_000 / 250)

    private func picture(_ width: Int, _ height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0.5, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage())).representation(using: .png, properties: [:]))
    }

    private func notebook(_ pictures: [Data]) throws -> Data {
        let cells = pictures.map { ["cell_type": "code", "source": "plot()", "outputs": [["output_type": "display_data", "data": ["image/png": $0.base64EncodedString()]]]] as [String: Any] }
        return try JSONSerialization.data(withJSONObject: ["nbformat": 4, "metadata": [:] as [String: Any], "cells": cells] as [String: Any])
    }

    func testNotebookThumbnailShowsItsTextWhenThePictureIsTooLarge() throws {
        func hasImage(_ picture: Data) throws -> Bool {
            try XCTUnwrap(MarkdownThumbnails.notebookBlocks(try notebook([picture]))).contains { if case .image = $0 { true } else { false } }
        }
        XCTAssertFalse(try hasImage(largePicture))
        XCTAssertTrue(try hasImage(try picture(300, 200)))
    }

    func testPageKeepsOrdinaryPicturesAndReplacesLargeOnes() throws {
        let ordinary = try picture(300, 200)
        let page = DocumentRenderer.page(data: try notebook([largePicture, ordinary]), kind: .notebook, fileName: "a.ipynb")
        XCTAssertTrue(page.html.contains(largePicture.base64EncodedString()))
        let shown = DocumentRenderer.limitingPictures(page).html
        XCTAssertFalse(shown.contains(largePicture.base64EncodedString()))
        XCTAssertTrue(shown.contains(ordinary.base64EncodedString()))
        XCTAssertEqual(shown.components(separatedBy: "<img ").count, 3, "a grey picture takes its place")
        let same = DocumentRenderer.page(data: try notebook([ordinary]), kind: .notebook, fileName: "a.ipynb")
        XCTAssertEqual(DocumentRenderer.limitingPictures(same).html, same.html)
    }

    func testMarkdownFilesAreChecked() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("picture-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: url) }
        let content = largePicture.base64EncodedString()
        // HTML in Markdown may write the address with character references.
        for text in ["![a](data:image/png;base64,\(content))", "<img src=\"data:image/png;base64,\(content)\">",
                     "<img src=\"&#100;ata:image/png;base64,\(content)\">", "<img src='data&#58;image/png;base64,\(content)'>",
                     "<img src=data&colon;image/png;base64,\(content)>"] {
            try Data("# A\n\n\(text)\n".utf8).write(to: url)
            XCTAssertFalse(try DocumentRenderer.page(for: url).html.contains(content), String(text.prefix(40)))
        }
    }
}
