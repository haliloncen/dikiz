import XCTest
@testable import Core

/// The .scad customizer header read "ÖZELLEŞTIRICI PARAMETRELERI" (root upper-casing of Turkish).
final class TextCaseTests: XCTestCase {
    func testTurkishHeadersKeepDottedCapitalI() {
        XCTAssertEqual("Özelleştirici parametreleri".uppercasedHeader(turkish: true), "ÖZELLEŞTİRİCİ PARAMETRELERİ")
        XCTAssertEqual("Bütün etiketler".uppercasedHeader(turkish: true), "BÜTÜN ETİKETLER")
        XCTAssertEqual("ılık".uppercasedHeader(turkish: true), "ILIK")
    }

    /// The EPS preview's section read "POSTSCRİPT (İLK SATIRLAR)": a brand keeps its root upper case.
    func testBrandNamesKeepRootUpperCase() {
        XCTAssertEqual("PostScript (ilk satırlar)".uppercasedHeader(turkish: true, keeping: ["PostScript"]), "POSTSCRIPT (İLK SATIRLAR)")
        XCTAssertEqual("PostScript (first lines)".uppercasedHeader(turkish: false, keeping: ["PostScript"]), "POSTSCRIPT (FIRST LINES)")
        XCTAssertEqual("İki PostScript, bir PostScript".uppercasedHeader(turkish: true, keeping: ["PostScript"]), "İKİ POSTSCRIPT, BİR POSTSCRIPT")
        XCTAssertEqual("içerik".uppercasedHeader(turkish: true, keeping: []), "İÇERİK")
        XCTAssertEqual("içerik".uppercasedHeader(turkish: true, keeping: [""]), "İÇERİK")
    }

    func testEnglishHeadersIgnoreTheRegion() {
        // Same result whatever Locale.current is: an English interface never gets "İ".
        XCTAssertEqual("Customizer parameters".uppercasedHeader(turkish: false), "CUSTOMIZER PARAMETERS")
        XCTAssertEqual("image".capitalisedFirst(turkish: false), "Image")
        XCTAssertEqual("içerik".capitalisedFirst(turkish: true), "İçerik")
        XCTAssertEqual("".capitalisedFirst(turkish: true), "")
    }
}
