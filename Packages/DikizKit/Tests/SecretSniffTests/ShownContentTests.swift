import Foundation
import XCTest
@testable import SecretSniff

/// Synthetic key text (not a real key): a PEM header and a fake base64 body.
let fakeKeyBody = "MIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678"
let fakeKey = "-----BEGIN RSA " + "PRIVATE KEY-----\n\(fakeKeyBody)\n\(fakeKeyBody)\n-----END RSA " + "PRIVATE KEY-----\n"

/// Regressions of the holistic review (2026-12-19): the secret check must cover exactly what a
/// viewer shows, wherever it lies and however it is encoded.
final class ShownContentTests: XCTestCase {
    func filler(_ bytes: Int) -> String {
        let line = "2026-12-19 09:00:00 INFO worker processed item 123456 in 12 ms\n"
        return String(repeating: line, count: bytes / line.utf8.count + 1)
    }

    func testKeyPastTheHeadIsFoundInEveryWindow() {
        for offset in [100, 2 * 1024 * 1024 + 10, 3 * 1024 * 1024 - 3, 3 * 1024 * 1024 + 1024 * 1024 - 20] {
            let text = filler(offset) + fakeKey + filler(200_000)
            XCTAssertTrue(SecretSniff.checkShown(text: text, fileName: "app.log").isSecret, "offset \(offset)")
            // The head-only check does not see it (why checkShown exists).
            if offset > SecretSniff.scanBytes {
                XCTAssertFalse(SecretSniff.check(fileName: "app.log", prefix: Data(text.utf8).prefix(SecretSniff.scanBytes)).isSecret)
            }
        }
        XCTAssertFalse(SecretSniff.checkShown(text: filler(5 * 1024 * 1024), fileName: "app.log").isSecret)
    }

    func testKeyAcrossAWindowBoundary() {
        // Put the key exactly across the first window edge after the head.
        let edge = SecretSniff.scanBytes - SecretSniff.windowOverlap + SecretSniff.windowBytes
        let pad = String(repeating: "x", count: edge - 40) + "\n"
        XCTAssertTrue(SecretSniff.checkShown(text: pad + fakeKey + filler(10_000), fileName: "a.txt").isSecret)
    }

    func testLineBreakEntitiesAreDecoded() {
        let xml = "<mxCell value=\"-----BEGIN RSA " + "PRIVATE KEY-----&#10;\(fakeKeyBody)&#xa;\(fakeKeyBody)&#10;-----END RSA " + "PRIVATE KEY-----\"/>"
        XCTAssertFalse(SecretSniff.check(fileName: "key.drawio", prefix: Data(xml.utf8)).isSecret, "raw scan is blind to entities")
        XCTAssertTrue(SecretSniff.checkShown(text: xml, fileName: "key.drawio").isSecret)
        XCTAssertNil(SecretSniff.withLineBreakEntitiesDecoded(Data("a &#38; b &amp; c".utf8)))
        XCTAssertEqual(SecretSniff.withLineBreakEntitiesDecoded(Data("a&#10;b&#x0D;c&#13".utf8)).map { String(decoding: $0, as: UTF8.self) }, "a\nb\nc&#13")
    }

    func testKeyInSQLComments() {
        let sql = "SELECT 1;\n-- " + fakeKey.split(separator: "\n").joined(separator: "\n-- ") + "\n"
        XCTAssertTrue(SecretSniff.check(fileName: "dump.sql", prefix: Data(sql.utf8)).isSecret)
        // A header alone in code is not a key.
        XCTAssertFalse(SecretSniff.check(fileName: "a.sql", prefix: Data("-- -----BEGIN RSA PRIVATE KEY-----\n-- -----END RSA PRIVATE KEY-----\n".utf8)).isSecret)
    }

    // MARK: ConfigMasking

    let value = "synthetic-value-0001"

    func testKubernetesSecretYAML() throws {
        let yaml = """
        apiVersion: v1
        data:
          tls.crt: c3ludGhldGljLWNlcnQ=
          tls.key: \(value)
        kind: Secret
        metadata:
          name: web-tls
        stringData:
          password: \(value)
          config.yaml: |
            user: admin
            pass: \(value)
        type: kubernetes.io/tls
        ---
        apiVersion: v1
        kind: ConfigMap
        data:
          LOG_LEVEL: debug
        """
        let r = try XCTUnwrap(ConfigMasking.mask(yaml, fileName: "web.yaml", languageID: "yaml"))
        XCTAssertEqual(r.reason, .kubernetesSecret)
        XCTAssertFalse(r.text.contains(value))
        XCTAssertFalse(r.text.contains("c3ludGhldGljLWNlcnQ="))
        for kept in ["tls.key:", "password:", "config.yaml: |", "name: web-tls", "kind: Secret", "LOG_LEVEL: debug", "type: kubernetes.io/tls"] {
            XCTAssertTrue(r.text.contains(kept), kept)
        }
    }

    func testSecretsFileAndSensitiveKeys() throws {
        let file = "db:\n  host: db.local\n  user: app\n  port: 5432\nlist:\n  - \(value)\n"
        let all = try XCTUnwrap(ConfigMasking.mask(file, fileName: "secrets.yaml", languageID: "yaml"))
        XCTAssertEqual(all.reason, .secretFile)
        XCTAssertFalse(all.text.contains("db.local") || all.text.contains(value))
        XCTAssertTrue(all.text.contains("host:") && all.text.contains("user:"))
        XCTAssertNil(ConfigMasking.mask(file, fileName: "values.yaml", languageID: "yaml"))
        XCTAssertTrue(ConfigMasking.isSecretsFileName("db-secret.yml"))
        XCTAssertFalse(ConfigMasking.isSecretsFileName("secretary.yaml"))

        let compose = """
        services:
          db:
            environment:
              POSTGRES_PASSWORD: \(value)
              POSTGRES_USER: app
              - API_TOKEN=\(value)
              REF_PASSWORD: ${DB_PASSWORD}
        """
        let c = try XCTUnwrap(ConfigMasking.mask(compose, fileName: "docker-compose.yml", languageID: "yaml"))
        XCTAssertFalse(c.text.contains(value))
        XCTAssertTrue(c.text.contains("POSTGRES_USER: app") && c.text.contains("${DB_PASSWORD}"))
    }

    func testJSONSecretsAndCredentials() throws {
        let creds = "{\"installed\":{\"client_id\":\"123.apps.example\",\"client_secret\":\"\(value)\",\"redirect_uris\":[\"http://localhost\"]}}"
        let r = try XCTUnwrap(ConfigMasking.mask(creds, fileName: "credentials.json", languageID: "json"))
        XCTAssertFalse(r.text.contains(value))
        XCTAssertTrue(r.text.contains("\"client_id\":\"123.apps.example\""))
        let manifest = "{\"apiVersion\":\"v1\",\"data\":{\"password\":\"c2VjcmV0\",\"user\":\"YWRtaW4=\"},\"kind\":\"Secret\",\"metadata\":{\"name\":\"db\"}}"
        let m = try XCTUnwrap(ConfigMasking.mask(manifest, fileName: "db.json", languageID: "json"))
        XCTAssertEqual(m.reason, .kubernetesSecret)
        XCTAssertFalse(m.text.contains("c2VjcmV0") || m.text.contains("YWRtaW4="))
        XCTAssertTrue(m.text.contains("\"name\":\"db\""))
        XCTAssertNil(ConfigMasking.mask("{\"name\":\"x\",\"tokens\":3}", fileName: "a.json", languageID: "json"))
    }

    func testTOMLAndINI() throws {
        let toml = "[database]\nhost = \"db\"\npassword = \"\(value)\"\napi_key=\(value)\n# password = old\n"
        let r = try XCTUnwrap(ConfigMasking.mask(toml, fileName: "config.toml", languageID: "toml"))
        XCTAssertFalse(r.text.contains(value))
        XCTAssertEqual(r.maskedValues, 2)
        XCTAssertTrue(r.text.contains("host = \"db\"") && r.text.contains("# password = old"))
    }
}
