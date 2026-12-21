import XCTest
@testable import Core

/// The end-to-end tools count a marker for a file only when its type (or extension) is the file's.
final class DikizMarkerTests: XCTestCase {
    static let swiftHandled = "2026-12-19 12:01:02.345 Df CodePreview[123:4567] [works.halil.dikiz:code] DIKIZ-HANDLED kind=preview appex=CodePreview family=code ext=swift uti=public.swift-source file=<mask.hash: 'Ab12=='>"
    static let pyHandled = "DIKIZ-HANDLED kind=preview appex=CodePreview family=code ext=py uti=public.python-script file=<mask.hash: 'Zz=='>"
    static let ok = "2026-12-19 12:01:02.400 Df CodePreview[123:4567] DIKIZ-RESULT ok appex=CodePreview ms=21"
    static let thumbHandled = "DIKIZ-HANDLED kind=thumbnail appex=TextThumbnail family=text ext=swift uti=public.swift-source file=<private>"

    func testParsesHandledLines() throws {
        let m = try XCTUnwrap(DikizMarker(line: Self.swiftHandled))
        XCTAssertEqual(m.kind, .handled)
        XCTAssertEqual(m.appex, "CodePreview")
        XCTAssertEqual(m.point, "preview")
        XCTAssertEqual(m.uti, "public.swift-source")
        XCTAssertEqual(m.ext, "swift")
        XCTAssertNil(m.verdict)
    }

    func testParsesResultLinesWithSpacesInTheError() throws {
        let ok = try XCTUnwrap(DikizMarker(line: Self.ok))
        XCTAssertEqual(ok.kind, .result)
        XCTAssertEqual(ok.verdict, "ok")
        XCTAssertEqual(ok.fields["ms"], "21")
        let err = try XCTUnwrap(DikizMarker(line: "DIKIZ-RESULT error appex=DataPreview error=DikizError.unreadable(\"bad header at 12\") more=1"))
        XCTAssertEqual(err.verdict, "error")
        XCTAssertEqual(err.appex, "DataPreview")
        XCTAssertEqual(err.fields["error"], "DikizError.unreadable(\"bad header at 12\") more=1")
        XCTAssertNil(err.fields["more"], "everything after error= is the error")
        let declined = try XCTUnwrap(DikizMarker(line: "DIKIZ-RESULT declined appex=PlainThumbnail reason=disabled"))
        XCTAssertEqual(declined.verdict, "declined")
        XCTAssertEqual(declined.fields["reason"], "disabled")
    }

    func testIgnoresOtherLines() {
        for line in ["", "DIKIZ-M0 probe=1", "DIKIZ-HANDLEDX kind=preview", "no marker here", "DIKIZ-", "DIKIZ-RESULTS ok"] {
            XCTAssertNil(DikizMarker(line: line), line)
        }
        XCTAssertEqual(MarkerAttribution.markers(fromLines: ["junk", Self.pyHandled, "DIKIZ-M0 x=1", Self.ok]).count, 2)
    }

    func testBelongsByTypeThenByExtension() throws {
        let swift = try XCTUnwrap(DikizMarker(line: Self.swiftHandled))
        XCTAssertTrue(swift.belongs(toFileOfType: "public.swift-source", extension: "swift"))
        XCTAssertTrue(swift.belongs(toFileOfType: "public.swift-source", extension: ""), "the type decides")
        XCTAssertFalse(swift.belongs(toFileOfType: "public.python-script", extension: "swift"), "same extension, other type")
        XCTAssertTrue(swift.belongs(toFileOfType: nil, extension: "SWIFT"), "type unknown: the extension decides")
        XCTAssertFalse(swift.belongs(toFileOfType: nil, extension: "py"))
        XCTAssertFalse(swift.belongs(toFileOfType: nil, extension: ""))

        // An extensionless file is matched by its type only; "-" is not an extension.
        let dotfile = try XCTUnwrap(DikizMarker(line: "DIKIZ-HANDLED kind=preview appex=PlainPreview family=plain ext=- uti=public.data file=x"))
        XCTAssertNil(dotfile.ext)
        XCTAssertTrue(dotfile.belongs(toFileOfType: "public.data", extension: ""))
        XCTAssertFalse(dotfile.belongs(toFileOfType: "public.plain-text", extension: ""))
        let noType = try XCTUnwrap(DikizMarker(line: "DIKIZ-HANDLED kind=preview appex=PlainPreview ext=- uti=- file=x"))
        XCTAssertFalse(noType.belongs(toFileOfType: nil, extension: ""), "nothing to compare: not this file")

        let result = try XCTUnwrap(DikizMarker(line: Self.ok))
        XCTAssertFalse(result.belongs(toFileOfType: "public.swift-source", extension: "swift"), "RESULT lines carry no type")
    }

    /// Background Quick Look work for other files (here a .py preview and a .swift thumbnail) is not ours.
    func testAttributionIgnoresOtherFiles() throws {
        let lines = [Self.pyHandled, "DIKIZ-RESULT ok appex=CodePreview ms=9", Self.thumbHandled,
                     "DIKIZ-RESULT ok appex=TextThumbnail ms=12"]
        let markers = MarkerAttribution.markers(fromLines: lines)
        let swift = MarkerAttribution.attribute(markers, fileUTI: "public.swift-source", fileExtension: "swift", point: "preview")
        XCTAssertNil(swift.handled, "a .py preview and a .swift THUMBNAIL are not this preview")
        XCTAssertNil(swift.result)
        XCTAssertEqual(swift.ignored, 4)

        let thumb = MarkerAttribution.attribute(markers, fileUTI: "public.swift-source", fileExtension: "swift", point: "thumbnail")
        XCTAssertEqual(thumb.handled?.appex, "TextThumbnail")
        XCTAssertEqual(thumb.result?.fields["ms"], "12", "the RESULT of the same appex")
        XCTAssertEqual(thumb.ignored, 2)
    }

    func testResultMustFollowTheHandledMarkerOfTheSameAppex() throws {
        let lines = ["DIKIZ-RESULT ok appex=CodePreview ms=1",                          // before: another request
                     Self.swiftHandled,
                     "DIKIZ-RESULT declined appex=DataPreview reason=disabled",           // another appex
                     "DIKIZ-RESULT ok appex=CodePreview ms=33"]
        let a = MarkerAttribution.attribute(MarkerAttribution.markers(fromLines: lines), fileUTI: "public.swift-source",
                                            fileExtension: "swift", point: "preview")
        XCTAssertEqual(a.handled?.appex, "CodePreview")
        XCTAssertEqual(a.result?.fields["ms"], "33")
        XCTAssertEqual(a.ignored, 2)

        let waiting = MarkerAttribution.attribute(MarkerAttribution.markers(fromLines: Array(lines.prefix(3))), fileUTI: "public.swift-source",
                                                  fileExtension: "swift", point: "preview")
        XCTAssertNotNil(waiting.handled)
        XCTAssertNil(waiting.result, "the earlier CodePreview result belongs to an earlier request")
    }

    func testRepeatedRequestsForTheSameFileAreNotIgnored() {
        let lines = [Self.swiftHandled, Self.swiftHandled, Self.ok]
        let a = MarkerAttribution.attribute(MarkerAttribution.markers(fromLines: lines), fileUTI: "public.swift-source",
                                            fileExtension: "swift", point: "preview")
        XCTAssertEqual(a.ignored, 0)
        XCTAssertEqual(a.result?.verdict, "ok")
    }

    /// The first RESULT after the first match is taken: a later request (background work for another file of the
    /// same type, or markers arriving while `--settle` keeps the window open) does not change the answer.
    func testFirstMatchAndFirstResultWin() {
        let two = [Self.swiftHandled, "DIKIZ-RESULT ok appex=CodePreview ms=21", "DIKIZ-RESULT error appex=CodePreview error=late"]
        let a = MarkerAttribution.attribute(MarkerAttribution.markers(fromLines: two), fileUTI: "public.swift-source",
                                            fileExtension: "swift", point: "preview")
        XCTAssertEqual(a.result?.fields["ms"], "21")
        XCTAssertEqual(a.result?.verdict, "ok")

        let handled = { (file: String) in "DIKIZ-HANDLED kind=preview appex=CodePreview family=code ext=swift uti=public.swift-source file=\(file)" }
        let settled = [handled("first"), "DIKIZ-RESULT ok appex=CodePreview ms=21",
                       handled("second"), "DIKIZ-RESULT declined appex=CodePreview reason=disabled"]
        let b = MarkerAttribution.attribute(MarkerAttribution.markers(fromLines: settled), fileUTI: "public.swift-source",
                                            fileExtension: "swift", point: "preview")
        XCTAssertEqual(b.handled?.fields["file"], "first")
        XCTAssertEqual(b.result?.verdict, "ok", "the later same-type request does not replace the first answer")
        XCTAssertEqual(b.ignored, 0, "same type: cannot be told apart, so not counted as other files' activity")
    }

    func testFuzzedLinesDoNotCrash() {
        var state: UInt64 = 0x9E3779B97F4A7C15
        let alphabet = Array("DIKIZ-HANDLEDRESULT =ext uti-.;'\"<>çğ🙂\t")
        for _ in 0..<500 {
            var s = "DIKIZ-"
            for _ in 0..<Int(state % 60) {
                state ^= state >> 12; state ^= state << 25; state ^= state >> 27
                s.append(alphabet[Int((state &* 2685821657736338717) % UInt64(alphabet.count))])
            }
            if let m = DikizMarker(line: s) { _ = m.belongs(toFileOfType: "public.data", extension: "x") }
        }
    }
}
