import XCTest
@testable import SecretSniff

/// Env files: no value may be visible while the status bar says "values masked".
/// All values are invented.
final class EnvMaskingTests: XCTestCase {
    let m = EnvMasking.mask

    func mask(_ text: String, _ dialect: EnvMasking.Dialect = .dotenv) -> String {
        EnvMasking.mask(text, dialect: dialect).text
    }

    func testCommentedAssignments() {
        XCTAssertEqual(mask("#DATABASE_URL=postgres://u:secretpw@h/db\n# OLD_KEY=secret-old-value\n"), "#DATABASE_URL=\(m)\n# OLD_KEY=\(m)\n")
        XCTAssertEqual(mask("  ## export OLD='secret' # was: x\n# old: secret\n"), "  ## export OLD='\(m)'\n# old: \(m)\n")
        // Anything else with "=" or ":" goes as a whole.
        XCTAssertEqual(mask("# see postgres://u:secretpw@h/db\n# set the password=secret\n"), "# \(m)\n# \(m)\n")
        // A value that goes on in the next comment lines.
        XCTAssertEqual(mask("# JSON={\n#   \"a\": \"secret\"\n# secret\n# }\n# done\nA=1"), "# JSON=\(m)\n\n\n\n# done\nA=\(m)")
        XCTAssertEqual(mask("# KEY=\"one\n# secret\nB=2\n# fine\n"), "# KEY=\"\(m)\"\n\nB=\(m)\n# fine\n")
    }

    func testPlainCommentsStay() {
        let text = "# Database settings\n# ------------------\n# ===== Mail (SMTP) =====\n#\n# don't commit this file\n"
        XCTAssertEqual(EnvMasking.mask(text), EnvMasking.Result(text: text, maskedValues: 0))
        // ... but not tokens inside them.
        XCTAssertEqual(mask("# old token sk_live_fake0123456789 expired\n# ==== c2VjcmV0cGFzczEyMw==\n"), "# old token \(m) expired\n# ==== \(m)\n")
    }

    func testEscapedQuotesInMultiLineValues() {
        let creds = "CREDS=\"{\n  \\\"private_key_id\\\": \\\"SECRETZZ\\\",\n  \\\"client_secret\\\": \\\"SECRETZZ\\\"\n}\"\nNEXT=1\n"
        XCTAssertEqual(mask(creds), "CREDS=\"\(m)\"\n\n\n\nNEXT=\(m)\n")
        XCTAssertEqual(mask("KEY=\"abc\\\"\nSECRETZZ\nend\"\nB=2"), "KEY=\"\(m)\"\n\n\nB=\(m)")
        // An escaped backslash does not escape the quote.
        XCTAssertEqual(mask("KEY=\"abc\\\\\"\nB=2"), "KEY=\"\(m)\"\nB=\(m)")
        // A second quoted part on the same line, and a comment with an apostrophe.
        XCTAssertEqual(mask("KEY=\"a\"'b\nSECRETZZ'\nB=2"), "KEY=\"\(m)\"\n\nB=\(m)")
        XCTAssertEqual(mask("KEY=\"a\" # don't\nB=2"), "KEY=\"\(m)\"\nB=\(m)")
    }

    func testUnquotedMultiLineValues() {
        XCTAssertEqual(mask("JSON={\n  \"a\": {\"b\": \"}\"},\n  \"c\": \"SECRETZZ\"\n}\nB=2"), "JSON=\(m)\n\n\n\nB=\(m)")
        XCTAssertEqual(mask("LIST=[\nSECRETZZ\n]\nB=2"), "LIST=\(m)\n\n\nB=\(m)")
        XCTAssertEqual(mask("KEY=abc\\\nSECRETZZ\\\nSECRETZZ\nB=2"), "KEY=\(m)\n\n\nB=\(m)")
        // A bracket that never closes ends at the next assignment.
        XCTAssertEqual(mask("PATTERN=[\nB=2\nC=3"), "PATTERN=\(m)\nB=\(m)\nC=\(m)")
        // The rest of a damaged value: whole lines, also base64 that ends like "KEY=".
        XCTAssertEqual(mask("KEY=abc\nSECRETZZ\nc2VjcmV0cGFzcw==\nc2VjcmV0cGFzc3c=\n\"client_secret\": \"SECRETZZ\"\n"), "KEY=\(m)\n\(m)\n\(m)\n\(m)\n\(m)\n")
    }

    func testOtherSyntaxes() {
        XCTAssertEqual(mask("KEY: secret\nsetenv KEY secret\nset -gx KEY secret\nexport KEY = secret\nPATH+=secret\n"),
                       "KEY: \(m)\nsetenv KEY \(m)\nset -gx KEY \(m)\nexport KEY = \(m)\nPATH+=\(m)\n")
        XCTAssertEqual(mask("secret without a key\n//host/:_authToken=secret\n"), "\(m)\n\(m)\n")
        XCTAssertEqual(mask("EMPTY=\nEMPTY2:\n\n"), "EMPTY=\nEMPTY2:\n\n")
        // Every kind of line break.
        XCTAssertEqual(mask("A=secret\rB=secret\r\n# note\rsecret\nC=1"), "A=\(m)\rB=\(m)\r\n# note\r\(m)\nC=\(m)")
        XCTAssertEqual(EnvMasking.mask(""), EnvMasking.Result(text: "", maskedValues: 0))
    }

    func testKeysOnlyListsLiveAssignments() {
        XCTAssertEqual(EnvMasking.keysOnly("# OLD=secret\nA=secret\nstray\n\nB: 'secret\nsecret'\nEMPTY=\n"), "A=\(m)\nB: '\(m)'\nEMPTY=")
    }

    func testEnvrcKeepsShellCodeReadable() {
        let text = """
        #!/usr/bin/env bash
        use flake
        set -euo pipefail
        PATH_add bin
        export AWS_SECRET=secret
        [ -f .secrets ] && export TOKEN="secret
        secret"
        if [ "$USER" = "x" ]; then source_env ..; fi
        # export OLD=secret
        curl -H "Authorization: Bearer fake0123456789fake0123456789" https://user:secret@example.org
        export NAME=$(pass show \\
          secret)
        """
        XCTAssertEqual(mask(text, .shell), """
        #!/usr/bin/env bash
        use flake
        set -euo pipefail
        PATH_add bin
        export AWS_SECRET=\(m)
        [ -f .secrets ] && export TOKEN="\(m)"

        if [ "$USER" = "x" ]; then source_env ..; fi
        # export OLD=\(m)
        curl -H "Authorization: Bearer \(m)" https://\(m)@example.org
        export NAME=\(m)

        """)
        XCTAssertEqual(EnvMasking.keysOnly(text, dialect: .shell), "export AWS_SECRET=\(m)\nexport NAME=\(m)")
    }

    // MARK: Fuzz

    /// Layouts of one value `M`; `.shell` ones are valid in `.envrc` too.
    static let layouts: [String] = [
        "K1=M", "export K1=M # note", "K1 = M", "K1=\"M\"", "K1='M'", "K1=`M`", "#K1=M", "# export K1=\"M\"", "## K1: M", "K1=$(echo M)",
        "K1=\"a\\\"b\nM\nmore M\"", "K1='line\nM\n'", "K1=\"{\n  \\\"id\\\": \\\"x\\\",\n  \\\"secret\\\": \\\"M\\\"\n}\"", "K1=abc\\\nM\\\nM",
        "K1=\"M\" K2='x\nM'", "K1=$(cat \\\n M)", "K1=(\n M\n M\n)",
    ]
    static let dotenvLayouts: [String] = layouts + [
        "K1: M", "K1: \"M\"", "setenv K1 M", "set -x K1 M", "JSON={\n  \"a\": \"M\",\n M\n}", "LIST=[\n  \"M\",\n  {\"b\": \"M\"}\n]",
        "# JSON={\n#  \"a\": \"M\"\n#  M\n# }", "# K1=\"a\n# M\n#\"", "postgres://u:M@h/db", "M", "  M  ", "K1=ab\nM\nM", "- M", "\"k\": \"M\"", "# db://u:M@h",
    ]

    /// Random documents from the layouts above: the value never shows, in no combination.
    func testValuesNeverShow() {
        var rng = SplitMix(seed: 0xE27)
        for (dialect, layouts) in [(EnvMasking.Dialect.dotenv, Self.dotenvLayouts), (.shell, Self.layouts)] {
            for marker in ["SECRETZZ", "s3cr3t-M4RK3R-0123456789"] {
                for i in 0..<600 {
                    let eol = ["\n", "\r\n", "\r"][rng.next(3)]
                    let parts = (0...rng.next(8)).map { _ in layouts[rng.next(layouts.count)] }
                    let text = (parts.joined(separator: "\n") + "\n").replacingOccurrences(of: "\n", with: eol).replacingOccurrences(of: "M", with: marker)
                    XCTAssertFalse(EnvMasking.mask(text, dialect: dialect).text.contains(marker), "\(dialect) #\(i): \(text)")
                    XCTAssertFalse(EnvMasking.keysOnly(text, dialect: dialect).contains(marker), "\(dialect) #\(i): \(text)")
                }
            }
        }
    }

    /// Damaged documents: flipped, removed and inserted bytes, truncation.
    func testValuesNeverShowInDamagedFiles() {
        let marker = "s3cr3t-M4RK3R-0123456789"
        var rng = SplitMix(seed: 0xBAD)
        var stillThere = 0
        for layout in Self.dotenvLayouts {
            for i in 0..<400 {
                var bytes = Array(("A=1\n" + layout + "\nB=2\n").replacingOccurrences(of: "M", with: marker).utf8)
                switch i % 4 {
                case 0: bytes = Array(bytes.prefix(rng.next(bytes.count + 1)))
                case 1: for _ in 0..<2 { bytes[rng.next(bytes.count)] = [10, 13, 32, 34, 35, 39, 58, 61, 92, 120][rng.next(10)] }
                case 2: for _ in 0..<2 { bytes.remove(at: rng.next(bytes.count)) }
                default: for _ in 0..<2 { bytes.insert([10, 13, 32, 34, 35, 39, 58, 61, 92, 120][rng.next(10)], at: rng.next(bytes.count)) }
                }
                let text = String(decoding: bytes, as: UTF8.self)
                if text.contains(marker) { stillThere += 1 }
                XCTAssertFalse(EnvMasking.mask(text).text.contains(marker), text)
                XCTAssertFalse(EnvMasking.keysOnly(text).contains(marker), text)
            }
        }
        XCTAssertGreaterThan(stillThere, 3000) // the test means something: most inputs keep the marker
    }

    func testLargeFilesAreFast() {
        for text in [String(repeating: "KEY_NAME=some value that is not short\n", count: 55_000), String(repeating: "\n", count: 2 << 20),
                     "K=\"" + String(repeating: "x\n", count: 1 << 20), "K={" + String(repeating: "{\n", count: 1 << 20), "#" + String(repeating: "a ", count: 1 << 20)] {
            let start = Date()
            _ = EnvMasking.mask(text)
            let s = Date().timeIntervalSince(start)
            print("PERF env_mask_2MB=\(Int(s * 1000))ms")
            XCTAssertLessThan(s, 1.0)
        }
    }

    // MARK: Cases from CodePreview and ContainerCore (their own maskers were replaced by this one)

    private func assertHidden(_ secrets: [String], in text: String, _ dialect: EnvMasking.Dialect = .dotenv, file: StaticString = #filePath, line: UInt = #line) {
        let masked = EnvMasking.mask(text, dialect: dialect).text, keys = EnvMasking.keysOnly(text, dialect: dialect)
        for s in secrets {
            XCTAssertFalse(masked.contains(s), "preview shows «\(s)»: \(masked)", file: file, line: line)
            XCTAssertFalse(keys.contains(s), "thumbnail shows «\(s)»: \(keys)", file: file, line: line)
        }
    }

    func testCommentedSettings() {
        let text = """
        #DB_PASSWORD=fake-hunter2
        # API_KEY = fake-abc
        ## export TOKEN="fake one
        # fake two"
        # use DB_URL=fake-url for local work
        # password: fake-pass
        # postgres://fakeuser:fakepw@localhost/db
        # old key: fakeA1b2C3d4E5f6G7h8I9j0
        # fakeA1b2C3d4E5f6G7h8I9j0K1l2
        # https://hooks.example.invalid/services/T0/fakeA1b2C3d4E5f6G7h8I9
        #A='fake three
        B=1
        """
        assertHidden(["fake"], in: text)
    }

    func testNothingAfterTheClosingQuote() {
        for line in [#"SA="{"type":"fake_account","private_key":"fake-KEY-MATERIAL"}""#, #"P="abc"fake"#, #"P='it'\''s-fake'"#,
                     #"export A="x" B="fake""#, #"P="a" "fake""#, #"P=a # old value: fake"#, #"P="C:\" # fake"#, "P=`cmd` fake"] {
            assertHidden(["fake", "private_key"], in: line + "\nLAST=1\n")
            XCTAssertEqual(EnvMasking.mask(line + "\n").keys, 1, line)
        }
    }

    func testDamagedMultiLineValues() {
        // The quote never closes; the last base64 line looks like `KEY=`.
        assertHidden(["ZmFr"], in: "KEY=\"ZmFrZS1maXJzdC1saW5lLW9mLWtleQ\nZmFrZXNlY29uZGxpbmVvZmtleTEyMzQ1\nZmFrZQ4=\nZmFrZQ==\nPORT=80\n")
        // No quotes at all, wrapped by hand.
        for end in ["ZmFrZXRhaWwx=", "ZmFrZQ==", "ZmFr_Q8=", "ZmFrZQ==\"", "ZmFrZXNlY3JldGxpbmUxMjM0NTY3ODk="] {
            assertHidden(["ZmFr"], in: "KEY=ZmFrZXNlY3JldGxpbmUxMjM0NTY3ODkwMTIzNDU2Nzg5\n\(end)\nNEXT=1\n")
        }
        assertHidden(["fake"], in: "A=\"fake-one\nfake-two\nfake=three\nB=x\n")
    }

    func testShellCode() {
        let text = """
        use nix
        PATH_add bin
        [ -z "$X" ] && export TOKEN=fake-token
        if [ -f .env ]; then dotenv; fi
        export A="fake one
        fake two" B=fake
        curl -H "Authorization: fake" https://example.invalid
        login fakeA1b2C3d4E5f6G7h8I9j0
        export C=fake"three
        fake four"
        watch_file flake.nix
        """
        assertHidden(["fake"], in: text.replacingOccurrences(of: "flake", with: "f1ake"), .shell)
    }

    func testLayoutsFromArchives() {
        let value = "synthetic-value-0001"
        for s in ["A='x\n\(value)", "A=\"x\\\"\n\(value)\"", "A=x\n\(value)==", "\(value)", "//user:\(value)@host", "# curl -H a=\(value)"] { assertHidden([value], in: s) }
    }

    /// Random files: no piece of any value (4 characters and up) is left in either output.
    func testNoPieceOfAValueSurvives() {
        // Other runs: DIKIZ_FUZZ_SEED=<n>.
        var seed = ProcessInfo.processInfo.environment["DIKIZ_FUZZ_SEED"].flatMap(UInt64.init) ?? 7
        func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        // Digits and these letters occur in no key and no comment below.
        let letters = Array("0123456789qzxj")
        func secret(_ n: Int) -> String { String((0..<n).map { _ in letters[next(letters.count)] }) }
        for round in 0..<2_000 {
            var text = "", secrets: [String] = []
            func value() -> String { let s = secret(4 + next(30)); secrets.append(s); return s }
            for _ in 0..<(1 + next(8)) {
                let key = ["API_KEY", "db_password", "Token", "A", "apiSecret"][next(5)], gap = ["", " "][next(2)]
                switch next(13) {
                case 0: text += "\(key)=\(value())"
                case 1: text += "export \(key)\(gap)=\(gap)\"\(value())\""
                case 2: text += "\(key)='\(value())\n\(value())=\n\(value())'\(value())"
                case 3: text += "\(key)=\"\(value())\n\(value())"                       // never closed
                case 4: text += "#\(gap)\(key)\(gap)=\(gap)\(value())"
                case 5: text += "# \(key)=\"\(value())\n# \(value())\n# \(value())\""
                case 6: text += "\(key)=\"{\"a\":\"\(value())\",\"b\":\"\(value())\"}\""
                case 7: text += "\(key)=\(value()) # \(value())"
                case 8: text += "\(key): \(value())"
                case 9: text += "\(key)=\"\(value())\\\" \(value())\" \(value())"
                case 10: // stray lines of a wrapped key
                    let line = Data((0..<(8 + next(30))).map { _ in UInt8(next(256)) }).base64EncodedString()
                    secrets.append(line)
                    text += line + ["", "\""][next(2)] + "\n" + value()
                case 11: text += "\(key)=`\(value())`;export \(key)=\(value())"
                default: text += "# see the docs"
                }
                text += ["\n", "\r\n", "\n\n"][next(3)]
            }
            for output in [EnvMasking.mask(text).text, EnvMasking.keysOnly(text)] {
                for s in secrets {
                    let units = Array(s)
                    for i in 0...(units.count - 4) where output.contains(String(units[i..<(i + 4)])) {
                        return XCTFail("round \(round): «\(String(units[i..<(i + 4)]))» of «\(s)» is left\n--- file\n\(text)\n--- shown\n\(output)")
                    }
                }
            }
        }
    }
}
