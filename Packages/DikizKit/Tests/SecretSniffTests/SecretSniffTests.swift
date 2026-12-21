import XCTest
@testable import SecretSniff

/// All key material below is synthetic: base64 of phrases like "fake-key-for-tests-only".
/// Nothing here is, or was derived from, a real key.
final class SecretSniffTests: XCTestCase {
    static let fakeBody = "ZmFrZS1rZXktZm9yLXRlc3RzLW9ubHktZmFrZS1rZXktZm9yLXRlc3RzLW9ubHk="

    func pem(_ label: String, headers: String = "") -> String {
        "-----BEGIN \(label)-----\n\(headers)\(Self.fakeBody)\n\(Self.fakeBody)\n-----END \(label)-----\n"
    }

    func verdict(_ text: String, name: String = "sample") -> SecretSniff.Verdict {
        SecretSniff.check(fileName: name, prefix: Data(text.utf8))
    }

    // MARK: Content rules

    func testSyntheticPEMHeaderIsSecret() throws {
        let fake = "-----BEGIN OPENSSH PRIVATE KEY-----\nZmFrZS1rZXktZm9yLXRlc3RzLW9ubHk=\n-----END OPENSSH PRIVATE KEY-----\n"
        XCTAssertTrue(SecretSniff.check(fileName: "deploy", prefix: Data(fake.utf8)).isSecret)
        XCTAssertTrue(SecretSniff.check(url: fixture("fake-key.txt")).isSecret)
    }

    func testPrivateKeyVariants() {
        for label in ["RSA PRIVATE KEY", "EC PRIVATE KEY", "DSA PRIVATE KEY", "PRIVATE KEY",
                      "ENCRYPTED PRIVATE KEY", "OPENSSH PRIVATE KEY"] {
            XCTAssertEqual(verdict(pem(label)), .secret(reason: "pem-private-key"), label)
        }
        // Legacy encrypted PEM with headers.
        XCTAssertTrue(verdict(pem("RSA PRIVATE KEY", headers: "Proc-Type: 4,ENCRYPTED\nDEK-Info: AES-128-CBC,00112233445566778899AABBCCDDEEFF\n\n")).isSecret)
        // PGP armor with a Version header and a blank line.
        XCTAssertTrue(verdict("-----BEGIN PGP PRIVATE KEY BLOCK-----\nVersion: Fake 1.0\n\n\(Self.fakeBody)\n=AbCd\n-----END PGP PRIVATE KEY BLOCK-----\n").isSecret)
        // SSH2 (ssh.com) format.
        XCTAssertTrue(verdict("---- BEGIN SSH2 ENCRYPTED PRIVATE KEY ----\nComment: \"fake\"\n\(Self.fakeBody)\n---- END SSH2 ENCRYPTED PRIVATE KEY ----\n").isSecret)
        // JSON service-account style (escaped newlines).
        XCTAssertTrue(verdict("{\"type\": \"service_account\", \"private_key\": \"-----BEGIN PRIVATE KEY-----\\n\(Self.fakeBody)\\n-----END PRIVATE KEY-----\\n\"}").isSecret)
        // YAML block scalar, indented.
        XCTAssertTrue(verdict("tls:\n  key: |\n    -----BEGIN RSA PRIVATE KEY-----\n    \(Self.fakeBody)\n    -----END RSA PRIVATE KEY-----\n").isSecret)
        // CRLF line endings.
        XCTAssertTrue(verdict(pem("RSA PRIVATE KEY").replacingOccurrences(of: "\n", with: "\r\n")).isSecret)
    }

    func testCodeThatMentionsKeyHeadersIsClean() {
        let samples = [
            "const header = \"-----BEGIN RSA PRIVATE KEY-----\"\nconst other = \"abc\"\n",
            "if line.hasPrefix(\"-----BEGIN OPENSSH PRIVATE KEY-----\") { parsePrivateKeyMaterialFromInput(line) }\n",
            "KEY_HEADER = \"-----BEGIN PRIVATE KEY-----\\n\"\nassert data.startswith(KEY_HEADER)\n",
            "let pemPrivateKeyHeader = \"-----BEGIN PRIVATE KEY-----\"\nsomeVeryLongIdentifierName(arguments)\n",
            "/// Detects `-----BEGIN ... PRIVATE KEY-----` blocks (PEM, OpenSSH)\n",
            "-----BEGIN CERTIFICATE-----\n\(Self.fakeBody)\n-----END CERTIFICATE-----\n",
            "-----BEGIN PUBLIC KEY-----\n\(Self.fakeBody)\n-----END PUBLIC KEY-----\n",
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFakeFakeFake user@host\n",
            "let marker = \"PuTTY-User-Key-File-\"\n",
        ]
        for s in samples { XCTAssertEqual(verdict(s), .clean, s) }
    }

    func testKeysWithoutPlainBodyLines() {
        let body = Self.fakeBody
        let samples = [
            // Everything on one line, spaces instead of line breaks.
            "KEY=-----BEGIN PRIVATE KEY----- \(body) \(body) -----END PRIVATE KEY-----\n",
            // Arrays and concatenations of quoted lines.
            "const key = [\n  '-----BEGIN RSA PRIVATE KEY-----',\n  '\(body)',\n  '\(body)',\n  '-----END RSA PRIVATE KEY-----',\n].join('\\n')\n",
            "String key = \"-----BEGIN PRIVATE KEY-----\\n\" +\n    \"\(body)\\n\" +\n    \"-----END PRIVATE KEY-----\";\n",
            "key = (b\"-----BEGIN EC PRIVATE KEY-----\\n\"\n       b\"\(body)\\n\")\n",
            // Commented out.
            "// -----BEGIN PRIVATE KEY-----\n// \(body)\n// -----END PRIVATE KEY-----\n",
            "# -----BEGIN PRIVATE KEY-----\n# \(body)\n",
        ]
        for s in samples { XCTAssertEqual(verdict(s), .secret(reason: "pem-private-key"), s) }
        let clean = [
            "let markers = [\"-----BEGIN RSA PRIVATE KEY-----\", \"-----BEGIN OPENSSH PRIVATE KEY-----\"]\n",
            "if text.contains(\"-----BEGIN PRIVATE KEY-----\") { return aVeryLongFunctionNameThatHasMoreThanFortyCharacters }\n",
            "Paste the key between -----BEGIN PRIVATE KEY----- and -----END PRIVATE KEY----- in the form.\n",
            "-----BEGIN PRIVATE KEY----- \n...\n-----END PRIVATE KEY-----\n",
        ]
        for s in clean { XCTAssertEqual(verdict(s), .clean, s) }
    }

    func testByteOrderMarkDoesNotHideALineStart() {
        let putty = "PuTTY-User-Key-File-3: ssh-ed25519\nEncryption: none\n"
        XCTAssertEqual(SecretSniff.check(fileName: "x", prefix: Data([0xEF, 0xBB, 0xBF]) + Data(putty.utf8)), .secret(reason: "putty"))
        XCTAssertEqual(SecretSniff.check(fileName: "x", prefix: Data([0xFF, 0xFE]) + putty.data(using: .utf16LittleEndian)!), .secret(reason: "putty"))
        let aws = "[default]\naws_secret_access_key = FakeSecretKeyForTestsOnly0123456789abcd\n"
        XCTAssertEqual(SecretSniff.check(fileName: "x", prefix: Data([0xEF, 0xBB, 0xBF]) + Data(aws.utf8)), .secret(reason: "aws-credentials"))
    }

    func testPuTTYKeyFile() {
        XCTAssertEqual(verdict("PuTTY-User-Key-File-3: ssh-ed25519\nEncryption: none\nComment: fake\n"), .secret(reason: "putty"))
        XCTAssertEqual(verdict("notes\nPuTTY-User-Key-File-2: ssh-rsa\n"), .secret(reason: "putty"))
    }

    func testKubeconfig() {
        let base = "apiVersion: v1\nkind: Config\nclusters:\n- name: c\ncontexts:\n- name: x\nusers:\n- name: u\n  user:\n"
        XCTAssertEqual(verdict(base + "    client-key-data: \(Self.fakeBody)\n"), .secret(reason: "kubeconfig"))
        XCTAssertEqual(verdict(base + "    token: fake-token-value-123\n"), .secret(reason: "kubeconfig"))
        XCTAssertEqual(verdict("{\"kind\": \"Config\", \"users\": [{\"user\": {\"token\": \"fake-token-value-123\"}}]}"), .secret(reason: "kubeconfig"))
        // client-key-data anywhere (even without kind: Config).
        XCTAssertTrue(verdict("users:\n- user:\n    client-key-data: \(Self.fakeBody)\n").isSecret)
        // Not a kubeconfig: a token field in other YAML, a path reference, empty values.
        XCTAssertEqual(verdict("kind: Deployment\nspec:\n  token: not-a-kubeconfig-value\n"), .clean)
        XCTAssertEqual(verdict(base + "    client-key: /path/to/client.key\n    client-certificate: /path/c.crt\n"), .clean)
        XCTAssertEqual(verdict(base + "    token:\n"), .clean)
        // What `kubectl config view` prints, and templates.
        XCTAssertEqual(verdict(base + "    token: REDACTED\n    client-key-data: DATA+OMITTED\n"), .clean)
        XCTAssertEqual(verdict(base + "    token: {{ .Values.token }}\n    password: ${PASSWORD}\n"), .clean)
        // Many other mentions of "Config" before the real one.
        XCTAssertEqual(verdict(String(repeating: "# kind: ConfigMap\n", count: 100) + base + "    token: fake-token-value-123\n"), .secret(reason: "kubeconfig"))
        XCTAssertEqual(verdict("{\"users\":[{\"user\":{\"token\":\"fake-token-value-123\"}}],\"kind\":\"Config\"}"), .secret(reason: "kubeconfig"))
    }

    /// `kind: ConfigMap` is not `kind: Config`: ordinary manifests stay readable.
    func testManifestsAreNotKubeconfigs() {
        let samples = [
            "apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: app\n---\napiVersion: v1\nkind: Secret\nstringData:\n  password: fake-password-value\n  token: fake-token-value-123\n",
            "apiVersion: v1\nkind: ConfigMap\ndata:\n  users: many\n  password: fake-password-value\n",
            "apiVersion: example.org/v1\nkind: Configuration\nusers:\n- name: a\n  password: fake-password-value\n",
            "it('maps', () => {\n  const a = { kind: 'ConfigMap', users: [] }\n  expect(parse({ password: 'fake-password-value' }))\n})\n",
            "apiVersion: skaffold/v4beta6\nkind: Config\nbuild:\n  args:\n    token: fake-token-value-123\n", // no users: not a kubeconfig
        ]
        for s in samples { XCTAssertEqual(verdict(s, name: "app.yaml"), .clean, s) }
    }

    func testAWSCredentials() {
        let creds = "[default]\naws_access_key_id = AKIAFAKEFAKEFAKEFAKE\naws_secret_access_key = FakeSecretKeyForTestsOnly0123456789abcd\n"
        XCTAssertEqual(verdict(creds), .secret(reason: "aws-credentials"))
        XCTAssertTrue(verdict("[profile dev]\nAWS_SECRET_ACCESS_KEY=FakeSecretKeyForTestsOnly0123456789abcd\n").isSecret)
        // Source code using the name, and a script without a section header: clean.
        XCTAssertEqual(verdict("s3 = boto3.client('s3', aws_secret_access_key=os.environ['KEY'])\n"), .clean)
        XCTAssertEqual(verdict("export AWS_SECRET_ACCESS_KEY=${SECRET}\n"), .clean)
        XCTAssertEqual(verdict("[default]\naws_secret_access_key =\n"), .clean)
    }

    func testAWSKeyWithoutSection() {
        let key = "FakeSecretKeyForTestsOnly0123456789abcde" // exactly 40 characters, as real ones
        XCTAssertEqual(key.count, 40)
        for s in ["#!/bin/sh\nexport AWS_SECRET_ACCESS_KEY=\(key)\n", "AWS_SECRET_ACCESS_KEY: \"\(key)\"\n",
                  "{\"aws_secret_access_key\": \"\(key)\"}\n", "export AWS_SECRET_ACCESS_KEY=\(key); aws s3 ls\n"] {
            XCTAssertEqual(verdict(s), .secret(reason: "aws-credentials"), s)
        }
        // An env file shows its keys with masked values instead of the card.
        XCTAssertEqual(verdict("AWS_SECRET_ACCESS_KEY=\(key)\n", name: ".env"), .clean)
        XCTAssertEqual(verdict("AWS_SECRET_ACCESS_KEY=\(key)\n", name: ".envrc"), .clean)
        for s in [
            "AWS_SECRET_ACCESS_KEY=wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY\n",                             // AWS's documented sample
            "[Read the guide](https://example.org)\n\n    AWS_SECRET_ACCESS_KEY=your-secret-access-key\n",  // README
            "[setup]\nAWS_SECRET_ACCESS_KEY=your-secret-access-key\n",
            "[default]\naws_secret_access_key = <your secret access key>\n",
            "[default]\naws_secret_access_key = YOUR_SECRET_ACCESS_KEY\n",
            "values = [\n[1]\n]\nclient(aws_secret_access_key=settings.AWS_SECRET_ACCESS_KEY)\n",
            "aws_secret_access_key = 0123456789abcdef0123456789abcdef01234567\n",                            // a git hash, not a key
        ] { XCTAssertEqual(verdict(s), .clean, s) }
    }

    func testNPMToken() {
        XCTAssertEqual(verdict("//registry.npmjs.org/:_authToken=npm_FakeTokenForTests0123\n", name: ".npmrc"), .secret(reason: "npm-token"))
        XCTAssertEqual(verdict("//registry.npmjs.org/:_authToken=${NPM_TOKEN}\n", name: ".npmrc"), .clean)
        XCTAssertEqual(verdict("registry=https://registry.npmjs.org/\nsave-exact=true\n", name: ".npmrc"), .clean)
        // Registry syntax counts in any file, the bare keys in an npmrc only.
        XCTAssertEqual(verdict("RUN echo \"//registry.npmjs.org/:_authToken=npm_FakeTokenForTests0123\" > .npmrc\n"), .secret(reason: "npm-token"))
        XCTAssertEqual(verdict("//npm.example.org/private/:_password=ZmFrZS1wYXNzd29yZA==\n"), .secret(reason: "npm-token"))
        for line in ["_auth=ZmFrZTpmYWtlLXBhc3M=", "  _password = ZmFrZS1wYXNzd29yZA==", "_authToken=fake-token-value-123"] {
            XCTAssertEqual(verdict("registry=https://npm.example.org/\n\(line)\n", name: ".npmrc"), .secret(reason: "npm-token"), line)
        }
        XCTAssertEqual(verdict("_authToken=npm_FakeTokenForTests0123\n", name: "npmrc-backup"), .secret(reason: "npm-token"))
    }

    /// Ordinary code and documentation with `_auth` and `_password`: never hidden.
    func testCodeWithPasswordVariablesIsClean() {
        for s in [
            "class User:\n    def __init__(self, password):\n        self._password = password\n",
            "new_password = request.data['x']\n",
            "http_auth = HTTPBasicAuth(a, b)\n",
            "reset_password = serializers.CharField()\n",
            "    _password = hashlib.sha256(value).hexdigest()\n",
            "_password = os.environ[\"DB_PASSWORD\"]\n",
            "  _authToken = await storage.read(key: 'token');\n",
            "_authToken = authenticationService.currentToken2\n",
            "const line = `//registry.npmjs.org/:_authToken=${token}`\n",
            "const line = '//registry.npmjs.org/:_authToken=' + process.env.NPM_TOKEN\n",
            "fmt.Sprintf(\"//%s/:_authToken=%s\", host, token)\n",
            "Create an `.npmrc`:\n\n```\n//registry.npmjs.org/:_authToken=YOUR_NPM_TOKEN\n```\n",
            "//npm.pkg.github.com/:_authToken=<token>\n//registry.npmjs.org/:_authToken=npm_xxxxxxxxxxxx\n//registry.npmjs.org/:_authToken=npm_...\n",
            "//registry.npmjs.org/:_authToken=$NPM_TOKEN\n",
        ] {
            XCTAssertEqual(verdict(s, name: "sample.py"), .clean, s)
            XCTAssertEqual(verdict(s, name: "README.md"), .clean, s)
        }
    }

    func testUTF16TextIsScanned() {
        let text = pem("RSA PRIVATE KEY")
        var le = Data([0xFF, 0xFE]); le.append(text.data(using: .utf16LittleEndian)!)
        XCTAssertTrue(SecretSniff.check(fileName: "key.txt", prefix: le).isSecret)
        XCTAssertTrue(SecretSniff.check(fileName: "key.txt", prefix: text.data(using: .utf16BigEndian)!).isSecret)
    }

    func testBinaryKeyFiles() {
        // Synthetic DER headers only (structure bytes, no key material): never hex-dumped.
        let pkcs1 = Data([0x30, 0x82, 0x04, 0xA4, 0x02, 0x01, 0x00, 0x02, 0x82, 0x01, 0x01, 0x00, 0x00, 0x00])
        let pkcs8 = Data([0x30, 0x82, 0x04, 0xBE, 0x02, 0x01, 0x00, 0x30, 0x0D, 0x06, 0x09, 0x2A, 0x86, 0x48])
        let sec1 = Data([0x30, 0x77, 0x02, 0x01, 0x01, 0x04, 0x20, 0x00, 0x11, 0x22, 0x33, 0x44])
        for der in [pkcs1, pkcs8, sec1] {
            XCTAssertEqual(SecretSniff.check(fileName: "anything", prefix: der), .secret(reason: "binary-key"))
        }
        // Certificates (SEQUENCE, SEQUENCE) and PKCS#12 (version 3) are not keys by structure.
        let cert = Data([0x30, 0x82, 0x03, 0x00, 0x30, 0x82, 0x02, 0x00, 0xA0, 0x03, 0x02, 0x01, 0x02, 0x02])
        let p12 = Data([0x30, 0x82, 0x0A, 0x00, 0x02, 0x01, 0x03, 0x30, 0x82, 0x09, 0xC0, 0x06, 0x09, 0x2A])
        XCTAssertEqual(SecretSniff.check(fileName: "server.der", prefix: cert), .clean)
        XCTAssertEqual(SecretSniff.check(fileName: "blob", prefix: p12), .clean)
        // Any binary .key (with NULs) is a key; a text .key without a key block is not.
        XCTAssertEqual(SecretSniff.check(fileName: "server.key", prefix: Data([0x01, 0x00, 0x02, 0x00, 0x03, 0x00, 0x04, 0x00])), .secret(reason: "binary-key"))
        XCTAssertEqual(SecretSniff.check(fileName: "server.key", prefix: Data("license key text".utf8)), .clean)
        // Keychain and Java key stores by magic.
        XCTAssertTrue(SecretSniff.check(fileName: "store", prefix: Data(Array("kych".utf8) + [0, 1, 0, 0, 0, 0, 0, 0])).isSecret)
        XCTAssertTrue(SecretSniff.check(fileName: "store", prefix: Data([0xFE, 0xED, 0xFE, 0xED, 0, 0, 0, 2, 0, 0])).isSecret)
    }

    // MARK: Name and location rules

    func testSecretNames() {
        for name in ["id_rsa", "id_ed25519", "id_ecdsa_sk", "id_rsa_work", "id_ed25519.old", "kubeconfig",
                     "prod.kubeconfig", "kubeconfig-staging.yaml", ".netrc", "_netrc", ".pgpass", ".htpasswd",
                     "credentials", ".git-credentials", "cert.p12", "Cert.PFX", "AuthKey_FAKE.p8", "putty.ppk",
                     "release.jks", "login.keychain-db", "vault.kdbx", ".pypirc", ".dockercfg", ".s3cfg", ".vault-token", ".authinfo"] {
            XCTAssertTrue(SecretSniff.check(fileName: name, prefix: Data()).isSecret, name)
        }
        for name in ["id_ed25519.pub", "id_rsa-cert.pub", "README", "notes.txt", "identity.swift", "key.swift", ".env",
                     "kubeconfig_test.go", "id_rsa.go", "credentials.swift"] {
            XCTAssertFalse(SecretSniff.check(fileName: name, prefix: Data("hello".utf8)).isSecret, name)
        }
        XCTAssertFalse(SecretSniff.check(fileName: "id_ed25519.pub", prefix: Data("ssh-ed25519 AAAA fake".utf8)).isSecret)
    }

    func testLocations() {
        func name(_ path: String) -> SecretSniff.Verdict {
            SecretSniff.checkName((path as NSString).lastPathComponent, path: path)
        }
        XCTAssertEqual(name("/Users/x/.ssh/github"), .secret(reason: "location"))
        XCTAssertEqual(name("/Users/x/.ssh/known_hosts"), .clean)
        XCTAssertEqual(name("/Users/x/.ssh/config"), .clean)
        XCTAssertEqual(name("/Users/x/.ssh/github.pub"), .clean)
        XCTAssertEqual(name("/Users/x/.gnupg/private-keys-v1.d/ABCD.key"), .secret(reason: "location"))
        XCTAssertEqual(name("/Users/x/.kube/config"), .secret(reason: "location"))
        XCTAssertEqual(name("/Users/x/.docker/config.json"), .secret(reason: "location"))
        XCTAssertEqual(name("/Users/x/project/config"), .clean)
    }

    func testCleanText() {
        XCTAssertEqual(SecretSniff.check(fileName: "README", prefix: Data("hello".utf8)), .clean)
        XCTAssertEqual(SecretSniff.checkContent(Data()), .clean)
    }

    func testKeyBeyondFirstSniffBytesIsFoundByURLCheck() throws {
        let filler = String(repeating: "lorem ipsum dolor sit amet\n", count: 4000) // ~108 KB
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sniff-\(UUID().uuidString).txt")
        try (filler + pem("OPENSSH PRIVATE KEY")).write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(SecretSniff.check(url: url).isSecret)
    }

    /// A FIFO must not block: no content is read from anything but a regular file.
    func testFIFOIsNotOpened() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fifo-\(UUID().uuidString)")
        XCTAssertEqual(mkfifo(url.path, 0o600), 0)
        defer { try? FileManager.default.removeItem(at: url) }
        let start = Date()
        XCTAssertEqual(SecretSniff.check(url: url), .clean)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0)
    }

    func testCardTextIsLocalised() {
        defer { DisplayLanguage.override = nil }
        DisplayLanguage.override = .english
        XCTAssertEqual(SecretSniff.cardTitle, "Secret key file")
        XCTAssertEqual(SecretSniff.cardSubtitle, "Content is not shown.")
        XCTAssertEqual(SecretSniff.describe(reason: "pem-private-key"), "Private key block")
        DisplayLanguage.override = .turkish
        XCTAssertEqual(SecretSniff.cardTitle, "Gizli anahtar dosyası")
        XCTAssertEqual(SecretSniff.cardSubtitle, "İçerik gösterilmiyor.")
    }

    // MARK: Fuzz and performance

    func testFuzzMutationsNeverCrashOrHang() {
        let seeds = [
            pem("RSA PRIVATE KEY"), pem("OPENSSH PRIVATE KEY", headers: "Comment: x\n"),
            "PuTTY-User-Key-File-3: ssh-ed25519\nEncryption: none\n",
            "apiVersion: v1\nkind: Config\nusers:\n- user:\n    token: fake-token-value-123\n    client-key-data: \(Self.fakeBody)\n",
            "[default]\naws_secret_access_key = FakeSecretKeyForTestsOnly0123456789abcd\n",
            "//registry.npmjs.org/:_authToken=npm_FakeTokenForTests0123\n",
        ]
        var rng = SplitMix(seed: 0x5EC12E7)
        for seed in seeds {
            let original = [UInt8](seed.utf8)
            for i in 0..<240 {
                var bytes = original
                switch i % 4 {
                case 0: bytes = Array(bytes.prefix(rng.next(bytes.count + 1)))
                case 1: for _ in 0..<6 { bytes[rng.next(bytes.count)] = UInt8(truncatingIfNeeded: rng.next(256)) }
                case 2: bytes.insert(contentsOf: [UInt8](repeating: UInt8(rng.next(256)), count: rng.next(64)), at: rng.next(bytes.count))
                default: for _ in 0..<3 { bytes[rng.next(bytes.count)] = [0, 10, 13, 45, 92, 34, 58][rng.next(7)] }
                }
                let start = Date()
                _ = SecretSniff.check(fileName: "fuzz", prefix: Data(bytes))
                XCTAssertLessThan(Date().timeIntervalSince(start), 1.0)
            }
        }
        // Pathological inputs: many anchors (on many lines, and on one long line), huge runs.
        for unit in ["PRIVATE KEY BEGIN client-key-data _authToken [x]\n", "//r/:_authToken=abcdefgh1 _password=abcdefgh1 ",
                     "-----BEGIN PRIVATE KEY----- , , , , , , , ,", "kind: Config users: token: aws_secret_access_key=A ", "        _auth=a"] {
            let many = Data(String(repeating: unit, count: 20_000).utf8)
            let start = Date()
            _ = SecretSniff.checkContent(many)
            XCTAssertLessThan(Date().timeIntervalSince(start), 1.0, unit)
        }
    }

    /// Not a budget of Core.Limits: the cost every preview pays.
    func testScanOfTwoMegabytesIsFast() {
        let line = "let value = computeSomething(argument: 42) // comment with words\n"
        let data = Data(String(repeating: line, count: (2 << 20) / line.utf8.count).utf8)
        _ = SecretSniff.checkContent(data)
        var times: [Double] = []
        for _ in 0..<7 {
            let t = Date()
            XCTAssertEqual(SecretSniff.checkContent(data), .clean)
            times.append(Date().timeIntervalSince(t) * 1000)
        }
        let median = times.sorted()[times.count / 2]
        print("PERF secretsniff_scan_2MB_ms=\(String(format: "%.2f", median))")
        XCTAssertLessThan(median, 30)
    }
}

/// Deterministic RNG for fuzz loops (SplitMix64).
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func next(_ upper: Int) -> Int { upper <= 0 ? 0 : Int(nextUInt64() % UInt64(upper)) }
}
