import XCTest
@testable import SecretSniff

/// Turkish names of passwords (`parola`, `şifre`), with and without Turkish letters.
final class TurkishNamesTests: XCTestCase {
    static let names = ["parola", "PAROLA", "Parola", "sifre", "şifre", "Şifre", "ŞİFRE", "SİFRE", "ŞIFRE", "SIFRE", "db_sifre", "DB_ŞİFRE", "db-şifre",
                        "dbSifre", "dbŞifre", "DB_PAROLA", "kullaniciSifresi", "kullanıcı_şifresi", "veritabaniParolasi", "sifreler", "parolalar", "dbsifre",
                        "sifre2", "sifre_eski"]
    static let harmless = ["sifreleme", "şifreleme", "sifreli", "şifreli", "sifresiz", "sifrelenmis", "deşifre", "desifre", "sifre_uzunlugu", "şifreUzunluğu",
                           "parola_politikasi", "sifre_sifirlama", "şifre_süresi", "parolali", "fresco", "around", "karolar", "adres", "şehir"]

    func testNames() {
        for name in Self.names {
            XCTAssertTrue(SecretNames.isSensitiveKey(name), name)
            XCTAssertTrue(SecretNames.isSensitiveVariable(name), name)
        }
        for name in Self.harmless {
            XCTAssertFalse(SecretNames.isSensitiveKey(name), name)
            XCTAssertFalse(SecretNames.isSensitiveVariable(name), name)
        }
    }

    /// Every name in every kind of file, in all three forms and with every line break.
    func testValuesAreHidden() {
        let files: [(String, (String) -> String)] = [
            ("a.yaml", { "ad: demo\n\($0): FAKE1234\nic:\n  - \($0): \"FAKE5678\"\n    port: 80\n" }),
            ("a.json", { "{\"ad\": \"demo\", \"\($0)\": \"FAKE1234\", \"ic\": [{\"\($0)\": \"FAKE5678\", \"port\": 80}]}\n" }),
            ("a.toml", { "ad = \"demo\"\n\"\($0)\" = \"FAKE1234\"\n[ic]\n\"\($0)\" = 'FAKE5678'\nport = 80\n" }),
            ("a.ini", { "[db]\nad=demo\n\($0)=FAKE1234\n\($0) = FAKE5678\nport=80\n" }),
            ("a.properties", { "ad=demo\n\($0)=FAKE1234\nport=80\n" }),
            ("a.sh", { "AD=demo\nexport \($0)=FAKE1234\n\($0)='FAKE5678'\nPORT=80\n" }),
            ("a.py", { "ad = \"demo\"\n\($0) = \"FAKE1234\"\nayar = {\"\($0)\": \"FAKE5678\", \"port\": 80}\n" }),
            ("a.xml", { "<a><add key=\"\($0)\" value=\"FAKE1234\"/><port>80</port></a>\n" }),
            ("a.md", { "# Demo\n\n```yaml\n\($0): FAKE1234\nport: 80\n```\n" }),
        ]
        for (file, text) in files {
            for name in Self.names where !(name.contains("-") && ["a.sh", "a.py"].contains(file)) {
                let plain = text(name)
                for ending in ["\n", "\r\n", "\r"] {
                    let original = plain.replacingOccurrences(of: "\n", with: ending)
                    for form in [TextMasking.Form.preview, .thumbnail, .strict] {
                        let masked = TextMasking.mask(original, fileName: file, form: form)?.text ?? original
                        XCTAssertFalse(masked.contains("FAKE"), "\(file) \(name) \(form): \(masked)")
                        XCTAssertTrue(masked.contains("80"), "\(file) \(name)")
                        XCTAssertTrue(masked.contains(name), "\(file) \(name): the name keeps its letters")
                        XCTAssertFalse(masked.utf8.contains(TurkishNames.mark))
                    }
                }
            }
        }
    }

    func testHarmlessValuesStay() {
        for name in Self.harmless {
            for (file, text) in [("a.yaml", "\(name): AES256\n"), ("a.json", "{\"\(name)\": \"AES256\"}\n"), ("a.sh", "export \(name)=AES256\n"), ("a.ini", "\(name)=AES256\n")] {
                XCTAssertNil(TextMasking.mask(text, fileName: file), "\(file) \(name)")
            }
        }
    }

    func testEscapedNamesAndTexts() {
        for text in [#"{"\u015fifre": "FAKE1", "kullan\u0131c\u0131_\u015fifresi": "FAKE2", "\u015E\u0130FRE": "FAKE3"}"#] {
            XCTAssertFalse((TextMasking.mask(text, fileName: "a.json")?.text ?? text).contains("FAKE"))
        }
        XCTAssertNil(TextMasking.mask(#"{"\u015fehir": "Ankara", "sifre_hatali": "Şifre hatalı", "login.sifre.unuttum": "Şifremi unuttum"}"#, fileName: "tr.json"))
    }

    func testProseLabels() {
        for text in ["Kullanıcı: ada\nŞifre: Fake1234!\n", "Şifreniz: Fake1234!\n", "Yönetici şifresi = Fake1234!\n", "**Parola:** Fake1234!\n"] {
            let masked = TextMasking.mask(text, fileName: "a.txt")?.text ?? text
            XCTAssertFalse(masked.contains("Fake1234"), masked)
        }
        for text in ["Şifreleme AES-256 ile yapılır.\n", "Şifre en az sekiz karakter olmalı.\n", "Güneş doğarken şehir uyanır.\n", "Parola ve şifre aynı şeydir.\n"] {
            XCTAssertNil(TextMasking.mask(text, fileName: "a.txt"), text)
        }
        // The text of a form is no password.
        XCTAssertNil(TextMasking.mask("let labels = [\"sifre\": \"Şifre\", \"parola\": \"Parola\"]\n", fileName: "a.swift", languageID: "swift"))
    }

    /// Only a name with a syllable of a secret's word is read as ASCII; the syllable may end in a Turkish letter.
    func testOnlyNamesThatMayBeSecretAreRead() {
        for (text, read) in [("paş=1", "pas\u{7F}=1"), ("SEÇ: 1", "SEC\u{7F}: 1"), ("kullanıcı_token: x", "kullani\u{7F}ci\u{7F}_token: x"),
                             ("ö db.şifre ö", "ö db.s\u{7F}ifre ö"), ("şifre şifre", "s\u{7F}ifre s\u{7F}ifre")] {
            XCTAssertEqual(TurkishNames(text)?.text, read, text)
        }
        XCTAssertTrue(SecretNames.triggerSyllables.allSatisfy { $0.utf8.count == 3 && $0.utf8.allSatisfy { $0 >= 97 && $0 <= 122 } })
        for text in ["çok güzel", "başka", "token: ş", "şey=token", "şifre\u{7F}", "é password"] {
            XCTAssertNil(TurkishNames(text), text)
        }
    }

    func testLettersComeBack() throws {
        let text = "# İçöğüşı ŞİFRE\nşifre: FAKE\ngüneş: ışık\nçok_gizli_şifre: \"FAKE ş\"\nşehir: İzmir\n"
        XCTAssertEqual(try XCTUnwrap(TextMasking.mask(text, fileName: "a.yaml")).text.replacingOccurrences(of: CredentialMasking.mask, with: "*"),
                       "# İçöğüşı ŞİFRE\nşifre: *\ngüneş: ışık\nçok_gizli_şifre: \"*\"\nşehir: İzmir\n")
        // Only names that may be a secret's are changed for the scanners.
        XCTAssertNil(TurkishNames("güneş ışık İzmir şehir"))
        XCTAssertEqual(TurkishNames("güneş: 1\nşifre: 2")?.text, "güneş: 1\ns\u{7F}ifre: 2")
        XCTAssertNil(TurkishNames("şifre: \u{7F}"))
        XCTAssertEqual(TurkishNames.restored("s\u{7F}ifre S\u{7F}I\u{7F}FRE a\u{7F} \u{7F}"), "şifre ŞİFRE a\u{7F} \u{7F}")
    }
}
