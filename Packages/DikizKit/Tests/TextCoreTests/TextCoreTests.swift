import XCTest
@testable import TextCore

final class TextCoreTests: XCTestCase {
    func testUTF8() {
        let d = TextDecoding.decode(Data("merhaba dünya\n".utf8))
        XCTAssertEqual(d?.encodingName, "UTF-8")
        XCTAssertEqual(d?.lineEnding, .lf)
    }

    func testBOM() {
        let d = TextDecoding.decode(Data([0xEF, 0xBB, 0xBF]) + Data("a\r\nb".utf8))
        XCTAssertEqual(d?.hadBOM, true)
        XCTAssertEqual(d?.text, "a\r\nb")
        XCTAssertEqual(d?.lineEnding, .crlf)
    }

    func testTurkishCP1254() {
        // "şığ" in Windows-1254: FE FD F0 (invalid as UTF-8).
        let d = TextDecoding.decode(Data([0x61, 0xFE, 0xFD, 0xF0, 0x0A]))
        XCTAssertEqual(d?.encodingName, "Windows-1254")
        XCTAssertEqual(d?.text, "aşığ\n")
    }

    func testBinaryByNUL() {
        XCTAssertTrue(TextDecoding.looksBinary(Data([0x7F, 0x45, 0x4C, 0x46, 0x00, 0x01, 0x02])))
        XCTAssertNil(TextDecoding.decode(Data([0xCF, 0xFA, 0xED, 0xFE, 0x00, 0x00, 0x01, 0x00, 0x99])))
    }

    func testUTF16WithoutBOM() {
        let data = "hello world, this is text".data(using: .utf16LittleEndian)!
        XCTAssertFalse(TextDecoding.looksBinary(data))
        XCTAssertEqual(TextDecoding.decode(data)?.text, "hello world, this is text")
    }

    func testTruncatedUTF8KeepsUTF8() {
        let full = Data("çok güzel".utf8)
        let cut = full.prefix(full.count - 1) // cuts the 2-byte "l"? no: cuts last ASCII; cut inside ü below
        XCTAssertEqual(TextDecoding.decode(cut, truncated: true)?.encodingName, "UTF-8")
        let cut2 = Data("ü".utf8).prefix(1)
        XCTAssertEqual(TextDecoding.decode(Data("ab".utf8) + cut2, truncated: true)?.text, "ab")
    }
}
