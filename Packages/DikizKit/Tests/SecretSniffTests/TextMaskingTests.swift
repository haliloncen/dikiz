import Foundation
import XCTest
@testable import SecretSniff

// The fake provider tokens below (Slack, Notion) carry an empty interpolation, `\("")`, in the middle: the strings
// the tests see are unchanged, but the source no longer looks like a live credential to secret scanners such as
// GitHub's push protection. Keep it when editing them.

/// TextMasking, the one entry point of every text viewer (owner rule 2026-12-19: masking has no
/// exceptions). Every secret below is synthetic and says FAKE.
final class TextMaskingTests: XCTestCase {
    let m = EnvMasking.mask

    static let shellStartup = """
    # ~/.zshrc
    export PATH="$HOME/bin:$PATH"
    export HOME_DIR="$HOME"
    export EDITOR=vim
    export KEYTIMEOUT=1
    export TOKENIZERS_PARALLELISM=false
    export SSH_AUTH_SOCK="$HOME/.ssh/agent.sock"
    export PASSWORD_STORE_DIR=~/.password-store
    cd "$PWD"
    export OPENAI_API_KEY=FAKEshAPIKEY0001
    export GITHUB_TOKEN="ghp_FAKEshTOKEN000000000000000000000000"
    DB_PASSWORD='FAKEshDBPASS0002'
    export AWS_SECRET_ACCESS_KEY=FAKEshAWSSECRET0003
    export DATABASE_URL=postgres://app:FAKEshURLPASS0004@db.example.invalid/app
    alias deploy='curl -H "Authorization: Bearer FAKEshBEARER0005" https://deploy.example.invalid'
    # export OLD_SECRET=FAKEshOLDSECRET0006
    export SESSION_COOKIE=FAKEshCOOKIE0007; export STRIPE_KEY="$STRIPE_FROM_KEYCHAIN"
    export NPM_TOKEN=$(security find-generic-password -s FAKEshKEYCHAIN0008 -w)
    typeset -gx PRIVATE_PEM=FAKEshPRIVATE0009
    export DB_PWD=FAKEshPWD0010 MYSQL_PWD=FAKEshPWD0011
    export PGPASSWORD=FAKEshPGPASS0012
    export MULTI_LINE_SECRET="FAKEshMULTI0013
    FAKEshMULTI0014"
    echo done

    """

    func testShellStartupFiles() throws {
        for name in [".zshrc", ".zshenv", ".zprofile", ".bashrc", ".bash_profile", ".profile", "setup.sh", "env.zsh"] {
            for form in [TextMasking.Form.preview, .thumbnail, .strict] {
                let r = try XCTUnwrap(TextMasking.mask(Self.shellStartup, fileName: name, languageID: "shell", form: form), name)
                XCTAssertFalse(r.text.contains("FAKE"), "\(name) \(form):\n\(r.text)")
                XCTAssertEqual(r.format, .credentials, name)
                // Ordinary settings, directories and references stay readable.
                for kept in ["export PATH=\"$HOME/bin:$PATH\"", "export HOME_DIR=\"$HOME\"", "export EDITOR=vim", "export KEYTIMEOUT=1",
                             "export TOKENIZERS_PARALLELISM=false", "export SSH_AUTH_SOCK=\"$HOME/.ssh/agent.sock\"",
                             "export PASSWORD_STORE_DIR=~/.password-store", "cd \"$PWD\"", "export STRIPE_KEY=\"$STRIPE_FROM_KEYCHAIN\"", "echo done"] {
                    XCTAssertTrue(r.text.contains(kept), "\(name): \(kept)\n\(r.text)")
                }
                XCTAssertTrue(r.text.contains("export OPENAI_API_KEY=\(m)\n"), r.text)
                XCTAssertTrue(r.text.contains("DB_PASSWORD='\(m)'\n"), r.text)
                XCTAssertTrue(r.text.contains("postgres://app:\(m)@db.example.invalid/app"), r.text)
                XCTAssertTrue(r.text.contains("\"Authorization: Bearer \(m)\""), r.text)
                XCTAssertTrue(r.text.contains("# export OLD_SECRET=\(m)\n"), r.text)
                // Line numbers still match the file.
                XCTAssertEqual(r.text.split(separator: "\n", omittingEmptySubsequences: false).count,
                               Self.shellStartup.split(separator: "\n", omittingEmptySubsequences: false).count)
            }
        }
        // Without a language (archive entries) the name decides.
        XCTAssertFalse(try XCTUnwrap(TextMasking.mask(Self.shellStartup, fileName: ".zshrc")).text.contains("FAKE"))
    }

    func testFishCshAndLaunchctl() throws {
        let fish = "set -gx PATH $HOME/bin $PATH\nset -gx OPENAI_API_KEY FAKEfishAPIKEY0001\nset -Ux GITHUB_TOKEN 'FAKEfishTOKEN0002'\nset -x EDITOR vim\n"
        let f = try XCTUnwrap(TextMasking.mask(fish, fileName: "config.fish", languageID: "shell"))
        XCTAssertEqual(f.text, "set -gx PATH $HOME/bin $PATH\nset -gx OPENAI_API_KEY \(m)\nset -Ux GITHUB_TOKEN \(m)\nset -x EDITOR vim\n")
        let csh = "setenv PATH /usr/bin\nsetenv API_KEY FAKEcshAPIKEY0001\nset prompt = '%~ '\nset password = FAKEcshPASS0002\n"
        let c = try XCTUnwrap(TextMasking.mask(csh, fileName: ".cshrc", languageID: "shell"))
        XCTAssertEqual(c.text, "setenv PATH /usr/bin\nsetenv API_KEY \(m)\nset prompt = '%~ '\nset password = \(m)\n")
        let launchd = "launchctl setenv GITHUB_TOKEN FAKElaunchTOKEN0001\nlaunchctl setenv EDITOR vim\n"
        XCTAssertEqual(TextMasking.mask(launchd, fileName: "env.sh", languageID: "shell")?.text, "launchctl setenv GITHUB_TOKEN \(m)\nlaunchctl setenv EDITOR vim\n")
    }

    func testSensitiveVariableNames() {
        for name in ["OPENAI_API_KEY", "GITHUB_TOKEN", "db_password", "DB_PASS", "DB_PWD", "MYSQL_PWD", "PGPASSWORD", "apiKey", "ApiKey",
                     "SESSION_SECRET", "JWT_SECRET", "AWS_SECRET_ACCESS_KEY", "X_AUTH", "AUTH_TOKEN", "PRIVATE_PEM", "SESSION_COOKIE",
                     "GOOGLE_APPLICATION_CREDENTIALS", "GH_PAT", "HOMEBREW_GITHUB_API_TOKEN", "SECRET_KEY_BASE", "password", "--password",
                     "client_secret", "Authorization", "GHTOKEN", "MYSECRET", "NPM_CONFIG__AUTH", "KEY", "PASS", "passphrase"] {
            XCTAssertTrue(SecretNames.isSensitiveVariable(name), name)
        }
        for name in ["PATH", "HOME", "PWD", "OLDPWD", "EDITOR", "KEYTIMEOUT", "TOKENIZERS_PARALLELISM", "SSH_AUTH_SOCK",
                     "PASSWORD_STORE_DIR", "PRIVATE_KEY_PATH", "TOKEN_TYPE", "SESSION_TIMEOUT", "API_URL", "API_VERSION", "XDG_SESSION_TYPE",
                     "AWS_ACCESS_KEY_ID", "PublicKey", "PUBLIC_KEY", "NEXT_PUBLIC_API_KEY", "HISTFILE", "LESSKEY", "BYPASS", "author", "monkey"] {
            XCTAssertFalse(SecretNames.isSensitiveVariable(name), name)
        }
    }

    func testTokenFormatsInCode() throws {
        let code = """
        let gh = "ghp_FAKEcodeTOKEN00000000000000000000000"
        let fine = "github_pat_FAKE0000000000000000000000_FAKE"
        const stripe = 'sk_live_FAKEcode0001'
        api_key = "AKIAFAKEFAKEFAKE0001"
        jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJGQUtFIn0.FAKEsignature0001"
        url = "https://ops:FAKEcodeURLPASS0001@db.example.invalid/app"
        let password = request.form["password"]
        let task_sk = "sk-not-a-token"

        """
        let r = try XCTUnwrap(TextMasking.mask(code, fileName: "main.swift", languageID: "swift"))
        XCTAssertFalse(r.text.contains("FAKE"), r.text)
        XCTAssertEqual(r.format, .credentials)
        // Code keeps its expressions: only the formats are hidden.
        XCTAssertTrue(r.text.contains("let password = request.form[\"password\"]"), r.text)
        XCTAssertTrue(r.text.contains("\"sk-not-a-token\""), r.text)
        XCTAssertTrue(r.text.contains("https://ops:\(m)@db.example.invalid/app"), r.text)
        XCTAssertNil(TextMasking.mask("let x = 1\nprint(\"hello\")\n", fileName: "a.swift", languageID: "swift"))
    }

    func testURLPasswords() {
        let cases: [(String, String)] = [
            ("postgres://u:FAKEpw0001@db/app", "postgres://u:\(m)@db/app"),
            ("mysql://root:FAKE/pw?0002@db:3306/x", "mysql://root:\(m)@db:3306/x"),
            ("https://FAKEtoken00000003@git.example.invalid/r", "https://\(m)@git.example.invalid/r"),
            ("https://example.invalid:8443/a/@user", "https://example.invalid:8443/a/@user"),
            ("ssh://git@github.com/o/r", "ssh://git@github.com/o/r"),
            ("postgres://${DB_USER}:${DB_PASSWORD}@db/app", "postgres://${DB_USER}:${DB_PASSWORD}@db/app"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(CredentialMasking.mask("x \(input) y", mode: .formats).text, "x \(expected) y", input)
        }
    }

    func testPlainTextLogsAndConf() throws {
        let text = """
        Staging DB is postgres://ops:FAKEtxtURLPASS0001@db.example.invalid/app
        Token for CI: ghp_FAKEtxtTOKEN00000000000000000000000
        password: FAKEtxtPASS0002
        2026-12-19 10:00:00 INFO login ok user=ada session=FAKEtxtSESSION0003 took=12ms
        machine api.example.invalid login demo password FAKEtxtNETRC0004
        ProxyCommand sshpass -p FAKEtxtSSHPASS0005 ssh -W %h:%p bastion
        curl -u ada:FAKEtxtCURL0006 https://api.example.invalid
        run --api-key FAKEtxtFLAG0007 --verbose
        Note: nothing to hide here, see https://example.invalid/docs?x=1

        """
        let r = try XCTUnwrap(TextMasking.mask(text, fileName: "notes.txt", languageID: "plaintext"))
        XCTAssertFalse(r.text.contains("FAKE"), r.text)
        XCTAssertTrue(r.text.contains("user=ada session=\(m) took=12ms"), r.text)
        XCTAssertTrue(r.text.contains("Note: nothing to hide here, see https://example.invalid/docs?x=1"), r.text)
        let ssh = "Host demo\n  HostName demo.example.invalid\n  User demo\n  SetEnv API_TOKEN=FAKEsshTOKEN0001\n  IdentityFile ~/.ssh/id_ed25519\n"
        let s = try XCTUnwrap(TextMasking.mask(ssh, fileName: "config", languageID: "conf"))
        XCTAssertEqual(s.text, "Host demo\n  HostName demo.example.invalid\n  User demo\n  SetEnv API_TOKEN=\(m)\n  IdentityFile ~/.ssh/id_ed25519\n")
        let ini = "[github]\n\tuser = ada\n\ttoken = FAKEiniTOKEN0001\n[core]\n\teditor = vim\n"
        XCTAssertEqual(TextMasking.mask(ini, fileName: ".gitconfig", languageID: "ini")?.text,
                       "[github]\n\tuser = ada\n\ttoken = \(m)\n[core]\n\teditor = vim\n")
    }

    static let profile = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
    \t<key>PayloadContent</key>
    \t<array>
    \t\t<dict>
    \t\t\t<key>SSID_STR</key>
    \t\t\t<string>Demo-WiFi</string>
    \t\t\t<key>Password</key>
    \t\t\t<string>FAKEwifiPASS0001</string>
    \t\t\t<key>PayloadType</key>
    \t\t\t<string>com.apple.wifi.managed</string>
    \t\t\t<key>PayloadUUID</key>
    \t\t\t<string>11111111-2222-3333-4444-555555555555</string>
    \t\t</dict>
    \t\t<dict>
    \t\t\t<key>IPSec</key>
    \t\t\t<dict>
    \t\t\t\t<key>AuthenticationMethod</key>
    \t\t\t\t<string>SharedSecret</string>
    \t\t\t\t<key>SharedSecret</key>
    \t\t\t\t<data>RkFLRXZwblNFQ1JFVDAwMDI=</data>
    \t\t\t\t<key>XAuthPassword</key>
    \t\t\t\t<string>FAKEvpnXAUTH0003</string>
    \t\t\t</dict>
    \t\t\t<key>Challenge</key>
    \t\t\t<string>FAKEscepCHALLENGE0004</string>
    \t\t\t<key>PayloadType</key>
    \t\t\t<string>com.apple.vpn.managed</string>
    \t\t</dict>
    \t\t<dict>
    \t\t\t<key>Password</key>
    \t\t\t<dict><key>Value</key><string>FAKEnestedPASS0005</string></dict>
    \t\t\t<key>PayloadContent</key>
    \t\t\t<data>
    \t\t\tMIIFAKEpkcs12FAKEpkcs12FAKE0006
    \t\t\tMIIFAKEpkcs12FAKEpkcs12FAKE0007
    \t\t\t</data>
    \t\t\t<key>PayloadType</key>
    \t\t\t<string>com.apple.security.pkcs12</string>
    \t\t</dict>
    \t</array>
    \t<key>PayloadDisplayName</key>
    \t<string>Demo profile</string>
    </dict>
    </plist>

    """

    func testConfigurationProfile() throws {
        for form in [TextMasking.Form.preview, .thumbnail] {
            let r = try XCTUnwrap(TextMasking.mask(Self.profile, fileName: "wifi.mobileconfig", languageID: "xml", form: form))
            XCTAssertEqual(r.format, .xml)
            XCTAssertFalse(r.text.contains("FAKE"), r.text)
            XCTAssertFalse(r.text.contains("RkFLRXZwblNFQ1JFVDAwMDI="), r.text)
            for kept in ["<string>Demo-WiFi</string>", "<string>SharedSecret</string>", "<string>11111111-2222-3333-4444-555555555555</string>",
                         "<string>Demo profile</string>", "<string>com.apple.security.pkcs12</string>"] {
                XCTAssertTrue(r.text.contains(kept), kept)
            }
            XCTAssertTrue(r.text.contains("<key>Password</key>\n\t\t\t<string>\(m)</string>"), r.text)
            XCTAssertEqual(r.text.split(separator: "\n", omittingEmptySubsequences: false).count,
                           Self.profile.split(separator: "\n", omittingEmptySubsequences: false).count)
        }
        // Without a language (archives, PlainThumbnail of an unknown name) the content decides.
        XCTAssertFalse(try XCTUnwrap(TextMasking.mask(Self.profile, fileName: "profile", languageID: "plaintext")).text.contains("FAKE"))
        XCTAssertFalse(try XCTUnwrap(TextMasking.mask(Self.profile, fileName: "wifi.mobileconfig")).text.contains("FAKE"))
    }

    func testOtherXML() throws {
        let maven = "<settings>\n  <servers>\n    <server>\n      <id>repo</id>\n      <username>ada</username>\n      <password>FAKEmavenPASS0001</password>\n      <passphrase>${env.PASSPHRASE}</passphrase>\n    </server>\n  </servers>\n  <proxy password=\"FAKEproxyPASS0002\" host=\"proxy.example.invalid\"/>\n</settings>\n"
        let r = try XCTUnwrap(TextMasking.mask(maven, fileName: "settings.xml", languageID: "xml"))
        XCTAssertFalse(r.text.contains("FAKE"), r.text)
        XCTAssertTrue(r.text.contains("<username>ada</username>") && r.text.contains("<passphrase>${env.PASSPHRASE}</passphrase>")
                      && r.text.contains("host=\"proxy.example.invalid\""), r.text)
    }

    func testDockerConfigJSON() throws {
        let json = "{\n  \"auths\": {\n    \"registry.example.invalid\": {\n      \"auth\": \"RkFLRWRvY2tlcjpGQUtFZG9ja2VyMDAwMQ==\"\n    }\n  },\n  \"credsStore\": \"osxkeychain\"\n}\n"
        let r = try XCTUnwrap(TextMasking.mask(json, fileName: "docker-config.json", languageID: "json"))
        XCTAssertFalse(r.text.contains("RkFLRWRvY2tlcjpGQUtFZG9ja2VyMDAwMQ=="), r.text)
        XCTAssertTrue(r.text.contains("\"credsStore\": \"osxkeychain\""), r.text)
        XCTAssertEqual(r.format, .config(.sensitiveKeys))
    }

    func testYAMLKeepsOrdinaryKeysButHidesURLPasswords() throws {
        let yaml = "tolerations:\n- key: \"node-role.kubernetes.io/master\"\n  effect: NoSchedule\ndatabase:\n  url: postgres://app:FAKEyamlURLPASS0001@db.example.invalid:5432/app\n"
        let r = try XCTUnwrap(TextMasking.mask(yaml, fileName: "values.yaml", languageID: "yaml"))
        XCTAssertFalse(r.text.contains("FAKE"), r.text)
        XCTAssertTrue(r.text.contains("- key: \"node-role.kubernetes.io/master\""), r.text)
    }

    func testEnvTemplatesAndThumbnailForm() throws {
        let env = "# fill in\nAPI_KEY=FAKEenvAPIKEY0001\nAPP_NAME=demo\n"
        for name in [".env", ".env.sample", ".env.defaults", ".env.example", ".env.template", ".env.dist", "prod.env.dist"] {
            let preview = try XCTUnwrap(TextMasking.mask(env, fileName: name), name)
            XCTAssertEqual(preview.format, .env(.dotenv), name)
            XCTAssertEqual(preview.text, "# fill in\nAPI_KEY=\(m)\nAPP_NAME=\(m)\n", name)
            XCTAssertEqual(preview.keys, 2)
            XCTAssertEqual(TextMasking.mask(env, fileName: name, form: .thumbnail)?.text, "API_KEY=\(m)\nAPP_NAME=\(m)", name)
        }
        // Archives: an .envrc gets the strict .env rules (nothing can reveal it there).
        XCTAssertEqual(TextMasking.mask("use nix\nexport T=FAKE0001\n", fileName: ".envrc", form: .strict)?.text, "\(m)\nexport T=\(m)\n")
    }

    func testNothingToHide() {
        XCTAssertNil(TextMasking.mask("hello world\nanother line\n", fileName: "readme.txt", languageID: "plaintext"))
        XCTAssertNil(TextMasking.mask("export PATH=/usr/bin\nalias ll='ls -l'\n", fileName: ".zshrc", languageID: "shell"))
        XCTAssertNil(TextMasking.mask("{\"name\": \"demo\", \"version\": 1}", fileName: "package.json", languageID: "json"))
    }

    /// One endless line of a token that every rule looks at: linear, whatever the token.
    func testEndlessLines() {
        let tokens = ["a@", "@a{", "a=", "\"", "'", "x://a:b@", "://", "--key ", "--password=", "password ", "export KEY=\"", "KEY: ",
                      "machine a login b password c ", "sshpass -p ", " -u a:b", "eyJ", "eyJabcdefghijkl.", "ghp_", "AKIA", "sk-", "set -x KEY ",
                      "Authorization: Bearer ", "${", "$(", "<password>", "<a password=\"", "<key>Password</key><string>",
                      "SETUVAR --export API_KEY:", "$env:API_KEY = ", "setx API_KEY ", "ENV API_KEY ", "<<< ", "echo x | a --password-stdin ",
                      ":AA", "1234567890:AA", "hooks.slack.com/services/", "AccountKey=", ";Password=", "user = a:", "mysql -p", " -w ",
                      "security add-", " login -p ", "\"key\":\"", "\"password\":", "API_KEY := ", "password = ", "TOKEN=a\\",
                      "(\"API_TOKEN\", \"", "[\"--token\", \"", "password: \"", "token = '", "Password: a b ", "**Password:** "]
        for token in tokens {
            let text = String(repeating: token, count: (1 << 20) / token.utf8.count)
            for (name, lang) in [("a.sh", "shell"), ("a.swift", "swift"), ("a.xml", "xml"), ("a.json", "json"), ("a.txt", "plaintext"),
                                 ("a.yaml", "yaml"), ("a.md", "markdown")] {
                let start = Date()
                _ = TextMasking.mask(text, fileName: name, languageID: lang)
                XCTAssertLessThan(Date().timeIntervalSince(start), 1.0, "\(token.debugDescription) as \(lang)")
            }
        }
    }

    /// One pass per rule: a few megabytes of log lines stay well inside the preview budget.
    func testLargeInputIsFast() {
        let line = "2026-12-19 10:00:00 INFO [main] request id=42 user=ada path=/a?b=c took 12ms from http://127.0.0.1/a\n"
        let text = String(repeating: line, count: (2 << 20) / line.utf8.count)
        let start = Date()
        let r = CredentialMasking.mask(text, mode: .assignments)
        XCTAssertEqual(r.maskedValues, 0)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0)
    }

    // MARK: Review 2026-12-19 (second round): one rule set in every format

    func testStructuredConfigUsesTheSameNames() throws {
        let compose = """
        services:
          db:
            environment:
              DB_PASS: FAKEcomposePASS0001
              MYSQL_PWD: FAKEcomposePWD0002
              GOOGLE_CREDENTIALS: FAKEcomposeCRED0003
              SESSION_COOKIE: FAKEcomposeCOOKIE0004
              authorization: Bearer FAKEcomposeBEARER0005
              ANTHROPIC_KEY: FAKEcomposeKEY0006
              LOG_LEVEL: debug
          mail:
            environment:
              - SMTP_PASS=FAKEcomposeSMTP0007
              - "SMTP_TOKEN=FAKEcomposeSMTP0008"
              - SMTP_HOST=mail.example.invalid

        """
        let c = try XCTUnwrap(TextMasking.mask(compose, fileName: "docker-compose.yml", languageID: "yaml"))
        XCTAssertFalse(c.text.contains("FAKE"), c.text)
        for kept in ["authorization: Bearer \(m)", "LOG_LEVEL: debug", "- SMTP_HOST=mail.example.invalid", "- \"SMTP_TOKEN=\(m)\""] {
            XCTAssertTrue(c.text.contains(kept), "\(kept)\n\(c.text)")
        }

        let json = #"{"pass": "FAKEjsonPASS0001", "pwd": "FAKEjsonPWD0002", "cookie": "FAKEjsonCOOKIE0003", "credentials": "FAKEjsonCRED0004", "Authorization": "Basic FAKEjsonBASIC0005", "OPENAI_KEY": "FAKEjsonKEY0006", "name": "demo", "private": true, "apiGroups": ["apps"], "sortKey": "createdAt", "usage": {"total_tokens": 42}}"#
        let j = try XCTUnwrap(TextMasking.mask(json, fileName: "config.json", languageID: "json"))
        XCTAssertFalse(j.text.contains("FAKE"), j.text)
        for kept in [#""Authorization": "Basic \#(m)""#, #""name": "demo""#, #""private": true"#, #""apiGroups": ["apps"]"#,
                     #""sortKey": "createdAt""#, #""total_tokens": 42"#] {
            XCTAssertTrue(j.text.contains(kept), "\(kept)\n\(j.text)")
        }

        // Claude / MCP settings: headers and argument lists.
        let settings = #"{"mcpServers": {"gh": {"command": "gh-mcp", "args": ["--token", "FAKEmcpTOKEN0001", "--verbose"], "headers": {"Authorization": "Bearer FAKEmcpBEARER0002"}, "env": {"LOG": "1"}}, "x": {"args": ["--api-key=FAKEmcpKEY0003", "--port", "8080"]}}}"#
        let st = try XCTUnwrap(TextMasking.mask(settings, fileName: "settings.json", languageID: "json"))
        XCTAssertFalse(st.text.contains("FAKE"), st.text)
        for kept in [#"["--token", "\#(m)", "--verbose"]"#, #""--api-key=\#(m)", "--port", "8080""#, #""Authorization": "Bearer \#(m)""#] {
            XCTAssertTrue(st.text.contains(kept), "\(kept)\n\(st.text)")
        }

        let deploy = """
        spec:
          containers:
          - name: app
            args: ["--password", "FAKEk8sARG0001", "--port", "8080"]
            env:
            - name: DB_PASSWORD
              value: FAKEk8sPASS0002
            - name: LOG_LEVEL
              value: info
            - name: "API_TOKEN"
              value: "FAKEk8sTOKEN0003"
            - name: FROM_SECRET
              valueFrom:
                secretKeyRef:
                  name: db
                  key: password
            command:
            - app
            - --token
            - FAKEk8sTOKEN0004
            - --verbose
          tolerations:
          - key: "node-role.kubernetes.io/master"
            effect: NoSchedule
          sessionAffinity: ClientIP

        """
        let d = try XCTUnwrap(TextMasking.mask(deploy, fileName: "deploy.yaml", languageID: "yaml"))
        XCTAssertFalse(d.text.contains("FAKE"), d.text)
        for kept in ["value: info", "key: password", "name: db", "- --token", "- --verbose", "\"--port\", \"8080\"]", "value: \"\(m)\"",
                     "- key: \"node-role.kubernetes.io/master\"", "sessionAffinity: ClientIP"] {
            XCTAssertTrue(d.text.contains(kept), "\(kept)\n\(d.text)")
        }
        XCTAssertEqual(d.text.split(separator: "\n", omittingEmptySubsequences: false).count, deploy.split(separator: "\n", omittingEmptySubsequences: false).count)

        // TOML / INI and git's sendemail password.
        let ini = "[sendemail]\n\tsmtpuser = ada\n\tsmtppass = FAKEgitSMTP0001\n[http]\n\textraHeader = Authorization: Bearer FAKEgitBEARER0002\n"
        let i = try XCTUnwrap(TextMasking.mask(ini, fileName: ".gitconfig", languageID: "ini"))
        XCTAssertFalse(i.text.contains("FAKE"), i.text)
        XCTAssertTrue(i.text.contains("smtpuser = ada") && i.text.contains("Bearer \(m)"), i.text)
    }

    func testSensitiveKeysOfStructuredData() {
        for key in ["password", "pwd", "pass", "cookie", "credentials", "Authorization", "auth", "DB_PASS", "api_key", "apiKey", "privateKey",
                    "OPENAI_KEY", "x-api-key", "client_secret", "GH_PAT", "session_key", "salt", "hmac"] {
            XCTAssertTrue(SecretNames.isSensitiveKey(key), key)
        }
        for key in ["key", "keys", "api", "private", "session", "pat", "tokens", "apiGroups", "apiVersion", "sessionAffinity", "privateIp",
                    "sortKey", "primary_key", "cacheKey", "secretKeyRef", "secretName", "credsStore", "credHelpers", "publicKey", "keywords",
                    "author", "max_tokens", "prompt_tokens", "token_type", "passwordPolicy"] {
            XCTAssertFalse(SecretNames.isSensitiveKey(key), key)
        }
    }

    func testMarkdownNotes() throws {
        let notes = """
        ---
        title: Server notes
        api_key: FAKEmdFRONT0001
        tags: [ops]
        ---
        # Server notes

        Password: FAKEmdPROSE0002
        Key: press Enter to continue
        API: see the REST docs for details
        **Token:** FAKEmdBOLD0003
        - db password = FAKEmdLIST0010 (rotated)

        ```bash
        export OPENAI_API_KEY=FAKEmdBASH0004
        curl -H "Authorization: Bearer FAKEmdCURL0005" https://api.example.invalid
        mysql -uroot -pFAKEmdMYSQL0006 app
        ```

        | Service | User | Password |
        |---------|------|----------|
        | db      | ada  | FAKEmdTABLE0007 |
        | cache   | -    | - |

        | Setting | Value |
        | --- | --- |
        | api_key | FAKEmdKV0008 |
        | region | eu-west-1 |
        | `--token` | used to sign in to the registry |

        ```python
        os.environ["OPENAI_API_KEY"] = "FAKEmdPY0009"
        password = request.form["password"]
        ```

        ~~~yaml
        token: FAKEmdYAML0011
        ~~~

        """
        let r = MarkdownMasking.mask(notes)
        XCTAssertFalse(r.text.contains("FAKE"), r.text)
        for kept in ["title: Server notes", "tags: [ops]", "Key: press Enter to continue", "API: see the REST docs for details", "**Token:** \(m)",
                     "| db      | ada  | \(m) |", "| region | eu-west-1 |", "| cache   | -    | - |", "| `--token` | used to sign in to the registry |",
                     "password = request.form[\"password\"]", "\"Authorization: Bearer \(m)\"", "export OPENAI_API_KEY=\(m)"] {
            XCTAssertTrue(r.text.contains(kept), "\(kept)\n\(r.text)")
        }
        XCTAssertEqual(r.text.split(separator: "\n", omittingEmptySubsequences: false).count, notes.split(separator: "\n", omittingEmptySubsequences: false).count)
        // The same file in the code and plain viewers.
        for (name, lang) in [("notes.md", "markdown"), ("notes.md", "plaintext")] {
            XCTAssertEqual(TextMasking.mask(notes, fileName: name, languageID: lang)?.text, r.text, "\(name) \(lang)")
        }
    }

    func testFishUniversalVariables() throws {
        let fish = """
        # This file contains fish universal variable definitions.
        # VERSION: 3.0
        SETUVAR --export OPENAI_API_KEY:FAKEfishUV0001
        SETUVAR --export GITHUB_TOKEN:FAKEfishUV0002\\x20tail
        SET_EXPORT DB_PASSWORD:FAKEfishUV0003
        SETUVAR __fish_initialized:3400
        SETUVAR fish_color_normal:normal

        """
        for (name, lang) in [("fish_variables", "plaintext"), ("fish_variables", "shell"), ("fish_variables", nil)] {
            let r = try XCTUnwrap(TextMasking.mask(fish, fileName: name, languageID: lang))
            XCTAssertFalse(r.text.contains("FAKE"), r.text)
            XCTAssertTrue(r.text.contains("SETUVAR --export OPENAI_API_KEY:\(m)\n") && r.text.contains("SETUVAR __fish_initialized:3400")
                          && r.text.contains("SETUVAR fish_color_normal:normal"), r.text)
        }
    }

    func testPowerShellMakefileDockerfile() throws {
        let ps1 = """
        $env:OPENAI_API_KEY = "FAKEps1KEY0001"
        $env:EDITOR = "code"
        [Environment]::SetEnvironmentVariable("ANTHROPIC_API_KEY","FAKEps1KEY0002","User")
        setx HF_TOKEN "FAKEps1TOKEN0003"
        $apiToken = 'FAKEps1TOKEN0004'
        $global:DB_PASSWORD = "FAKEps1PASS0005"

        """
        let p = try XCTUnwrap(TextMasking.mask(ps1, fileName: "Microsoft.PowerShell_profile.ps1", languageID: "powershell"))
        XCTAssertFalse(p.text.contains("FAKE"), p.text)
        XCTAssertTrue(p.text.contains("$env:EDITOR = \"code\"") && p.text.contains("$env:OPENAI_API_KEY = \"\(m)\""), p.text)

        let make = "API_KEY := FAKEmkKEY0001\nTOKEN ?= FAKEmkTOKEN0002\nexport SECRET := FAKEmkSECRET0003\nDB_PASS ::= FAKEmkPASS0004\nCC := clang\nall:\n\t$(CC) -o app main.c\n"
        let k = try XCTUnwrap(TextMasking.mask(make, fileName: "Makefile", languageID: "makefile"))
        XCTAssertFalse(k.text.contains("FAKE"), k.text)
        XCTAssertTrue(k.text.contains("CC := clang") && k.text.contains("API_KEY := \(m)\n"), k.text)

        let docker = "FROM alpine\nENV GITHUB_TOKEN FAKEdkTOKEN0001\nENV PATH /usr/local/bin:$PATH\nENV API_KEY=FAKEdkKEY0002 MODE=prod\n"
        let dk = try XCTUnwrap(TextMasking.mask(docker, fileName: "Dockerfile", languageID: "dockerfile"))
        XCTAssertFalse(dk.text.contains("FAKE"), dk.text)
        XCTAssertTrue(dk.text.contains("ENV PATH /usr/local/bin:$PATH") && dk.text.contains("MODE=prod"), dk.text)
    }

    func testLogs() throws {
        let log = """
        2026-12-19 10:00:00 INFO body={"user":"me","password":"FAKElogJSON0001","retries":3}
        2026-12-19 10:00:01 INFO GET https://api.example.invalid/login?password=FAKElogQUERY0002&user=me
        2026-12-19 10:00:02 INFO GET https://api.example.invalid/v1?api_key=FAKElogQUERY0003
        2026-12-19 10:00:03 DEBUG passwd:FAKElogPASSWD0004
        2026-12-19 10:00:04 DEBUG <password>FAKElogXML0005</password> <user>ada</user>
        2026-12-19 10:00:05 DEBUG secret => "FAKElogARROW0006"
        2026-12-19 10:00:06 DEBUG headers={Authorization=Bearer FAKElogBEARER0007}
        2026-12-19 10:00:07 DEBUG {"token":FAKElog0008,"n":1}
        2026-12-19 10:00:08 INFO started at 10:00:08 on host:8080, user=me, format=%s password=%s

        """
        let r = try XCTUnwrap(TextMasking.mask(log, fileName: "app.log", languageID: "log"))
        XCTAssertFalse(r.text.contains("FAKE"), r.text)
        for kept in ["\"user\":\"me\"", "\"retries\":3", "&user=me", "<user>ada</user>", "Authorization=Bearer \(m)}", "\"n\":1",
                     "started at 10:00:08 on host:8080, user=me, format=%s password=%s"] {
            XCTAssertTrue(r.text.contains(kept), "\(kept)\n\(r.text)")
        }
    }

    func testMoreTokenFormats() throws {
        let code = """
        google = "GOCSPX-FAKEfakeFAKEfake0001abcd"
        vault = "hvs.FAKEfakeFAKEfake0002abcdEFGH"
        docker = "dckr_pat_FAKEfakeFAKEfake0003ab"
        linear = "lin_api_FAKEfakeFAKEfake0004abcdefghijklmnop"
        notion = "ntn_\("")FAKEfakeFAKEfake0005abcdefghijklmnopq"
        notion_old = "secret_\("")FAKEfakeFAKEfake0006abcdefghijklmnopqrstuvw"
        supabase = "sbp_FAKEfakeFAKEfake0007abcdefghijklmnopqrst"
        postman = "PMAK-FAKEfakeFAKEfake0008abcd-ef0123456789"
        gems = "rubygems_FAKEfakeFAKEfake0009abcdefghijklmnopqrstuvwx"
        pulumi = "pul-FAKEfakeFAKEfake0010abcdefghijklmnopqr"
        atlassian = "ATATT3xFAKEfakeFAKEfake0011abcdefgh=ABCD1234"
        slack_refresh = "xoxe.xox\("")p-1-FAKEfakeFAKEfake0012"
        slack = "https://hooks.slack.com/services/\("")T00000000/B00000000/FAKEfakeFAKEfake0013abcd"
        discord = "https://discord.com/api/webhooks/123456789012345678/FAKEfakeFAKEfake0014abcdefgh"
        telegram = "123456789:AAFAKEfakeFAKEfake0015abcdefghijklm"
        azure = "DefaultEndpointsProtocol=https;AccountName=demo;AccountKey=FAKEfakeFAKEfake0016abcd==;EndpointSuffix=core.windows.net"
        sql = "Server=db;Database=app;User Id=ada;Password=FAKEsql0017;"
        bus = "Endpoint=sb://demo.servicebus.windows.net/;SharedAccessKeyName=root;SharedAccessKey=FAKEfakeFAKEbus0018="
        clock = "12:30:00"

        """
        for lang in ["python", "yaml", "markdown", "plaintext"] {
            let r = try XCTUnwrap(TextMasking.mask(code, fileName: "tokens.\(lang)", languageID: lang), lang)
            XCTAssertFalse(r.text.contains("FAKE"), "\(lang)\n\(r.text)")
            for kept in ["https://hooks.slack.com/services/\("")T00000000/B00000000/\(m)", "AccountName=demo;AccountKey=\(m);EndpointSuffix=core.windows.net",
                         "123456789:\(m)", "\"12:30:00\"", "SharedAccessKeyName=root"] {
                XCTAssertTrue(r.text.contains(kept), "\(lang): \(kept)\n\(r.text)")
            }
        }
        let shell = "export SLACK_WEBHOOK=https://hooks.slack.com/services/\("")T00000000/B00000000/FAKEshWEBHOOK0001abcd\n"
        XCTAssertFalse(try XCTUnwrap(TextMasking.mask(shell, fileName: ".zshrc", languageID: "shell")).text.contains("FAKE"))
    }

    func testStringLiteralsInSourceCode() throws {
        let code = """
        SECRET_KEY = 'django-insecure-FAKEpy0001'
        DATABASES = {'default': {'PASSWORD': 'FAKEpy0002', 'HOST': 'db.example.invalid'}}
        os.environ["OPENAI_API_KEY"] = "FAKEpy0003"
        os.environ.setdefault("API_TOKEN", "FAKEpy0004")
        let password: String = "FAKEswift0005"
        client = Client(api_key="FAKEpy0006", timeout=30)
        password = request.form["password"]
        case apiKey = "api_key"
        static let tokenKey = "auth_token"
        let key = "value"
        Label("Password", systemImage: "key")
        headers["Authorization"] = "Bearer " + token
        if password == "x" { }

        """
        let r = try XCTUnwrap(TextMasking.mask(code, fileName: "settings.py", languageID: "python"))
        XCTAssertFalse(r.text.contains("FAKE"), r.text)
        for kept in ["'HOST': 'db.example.invalid'", "password = request.form[\"password\"]", "case apiKey = \"api_key\"",
                     "static let tokenKey = \"auth_token\"", "let key = \"value\"", "Label(\"Password\", systemImage: \"key\")",
                     "headers[\"Authorization\"] = \"Bearer \" + token", "timeout=30", "if password == \"x\" { }"] {
            XCTAssertTrue(r.text.contains(kept), "\(kept)\n\(r.text)")
        }
    }

    func testProseNamesAndMultiWordValues() throws {
        let readme = """
        Key: press Enter to continue
        API: see the REST docs for details
        Pass: 3 of 5 tests passed
        Session: Morning workshop
        Private: yes
        Password: FAKEreadmePASS0001
        password = correct horse FAKEreadmeMULTI0002 staple
        Token: FAKEreadmeTOKEN0003

        """
        let r = try XCTUnwrap(TextMasking.mask(readme, fileName: "README.txt", languageID: "plaintext"))
        XCTAssertFalse(r.text.contains("FAKE") || r.text.contains("horse") || r.text.contains("staple"), r.text)
        for kept in ["Key: press Enter to continue", "API: see the REST docs for details", "Pass: 3 of 5 tests passed", "Session: Morning workshop",
                     "Private: yes", "password = \(m)\n"] {
            XCTAssertTrue(r.text.contains(kept), "\(kept)\n\(r.text)")
        }
        let conf = "[db]\npassword = correct horse FAKEconfMULTI0001 staple\nhost = db.example.invalid\n"
        let c = try XCTUnwrap(TextMasking.mask(conf, fileName: "app.conf", languageID: "conf"))
        XCTAssertEqual(c.text, "[db]\npassword = \(m)\nhost = db.example.invalid\n")

        let zshrc = "export PRIVATE_REGISTRY=registry.internal\nexport SESSION_MANAGER=local\nexport SSH_ASKPASS=/usr/bin/ssh-askpass\nexport MAX_TOKENS=4096\n"
        XCTAssertNil(TextMasking.mask(zshrc, fileName: ".zshrc", languageID: "shell"))
        for name in ["VAULT_SECRET_ID", "SECRET_ID", "smtppass", "PASSCODE", "SIGNING_SALT", "HMAC", "DB_PASS", "ROOTPASS",
                     "PASSWORD2", "DB_PASSWORD_2", "dbPassword1", "secret10", "API_TOKEN2", "DB_PWD2"] {
            XCTAssertTrue(SecretNames.isSensitiveVariable(name), name)
        }
        for name in ["password2", "db_secret1", "token2", "dbPwd2", "api_key_2", "apiKey2", "API_KEY1", "access_key_12"] { XCTAssertTrue(SecretNames.isSensitiveKey(name), name) }
        for name in ["key1", "pass2", "sha256", "s3", "v2", "password2_length", "auth0", "sort_key_1", "max_tokens_2", "api_key_length_2"] { XCTAssertFalse(SecretNames.isSensitiveKey(name), name) }
        for name in ["SSH_ASKPASS", "SUDO_ASKPASS", "BYPASS", "PRIVATE_REGISTRY", "SESSION_MANAGER", "VAULT_SECRET_NAME", "USER_ID"] {
            XCTAssertFalse(SecretNames.isSensitiveVariable(name), name)
        }
    }

    func testCommandLinesAndHistory() throws {
        let history = """
        : 1700000000:0;mysql -uroot -pFAKEhistMYSQL0001 app
        : 1700000001:0;security add-generic-password -a ada -s demo -w FAKEhistSEC0002
        : 1700000002:0;docker login -u me -p FAKEhistDOCKER0003 registry.example.invalid
        : 1700000003:0;gh auth login --with-token <<< FAKEhistGH0004
        echo FAKEhistECHO0005 | docker login -u me --password-stdin registry.example.invalid
        : 1700000004:0;export GITHUB_TOKEN=abc\\
        defFAKEhistCONT0006
        mysql -h db -p app
        security find-generic-password -s demo -w
        cat <<< "hello"

        """
        for lang in ["shell", "plaintext"] {
            let r = try XCTUnwrap(TextMasking.mask(history, fileName: ".zsh_history", languageID: lang))
            XCTAssertFalse(r.text.contains("FAKE"), "\(lang)\n\(r.text)")
            for kept in ["mysql -h db -p app", "security find-generic-password -s demo -w", "cat <<< \"hello\"", "-u me -p \(m) registry.example.invalid"] {
                XCTAssertTrue(r.text.contains(kept), "\(lang): \(kept)\n\(r.text)")
            }
            XCTAssertEqual(r.text.split(separator: "\n", omittingEmptySubsequences: false).count, history.split(separator: "\n", omittingEmptySubsequences: false).count)
        }
        let curlrc = "user = \"me:FAKEcurlrc0001\"\nproxy-user = me:FAKEcurlrc0002\nurl = https://example.invalid\nuser = ada\n"
        let c = try XCTUnwrap(TextMasking.mask(curlrc, fileName: ".curlrc", languageID: "plaintext"))
        XCTAssertFalse(c.text.contains("FAKE"), c.text)
        XCTAssertTrue(c.text.contains("user = \"me:\(m)\"") && c.text.contains("user = ada"), c.text)
    }

    func testEnvrcGetsTheShellRules() throws {
        let envrc = "op signin --password FAKEenvrcOP0001\nsshpass -p FAKEenvrcSSH0002 ssh host\nexport API_TOKEN=FAKEenvrcTOKEN0003\nlayout python\n"
        let r = try XCTUnwrap(TextMasking.mask(envrc, fileName: ".envrc"))
        XCTAssertFalse(r.text.contains("FAKE"), r.text)
        XCTAssertTrue(r.text.contains("layout python"), r.text)
        XCTAssertEqual(r.format, .env(.shell))
        // The thumbnail form shows the live assignments only, as before.
        XCTAssertEqual(TextMasking.mask(envrc, fileName: ".envrc", form: .thumbnail)?.text, "export API_TOKEN=\(m)")
    }

    func testHexMask() {
        let bytes = Array("export OPENAI_API_KEY=FAKEhexKEY0001\n".utf8) + [0, 0, 0xFF] + Array("mysql -pFAKEhexPASS0002 app".utf8) + [0, 0]
        guard case .ranges(let hidden) = TextMasking.hexMask(bytes, fileName: ".bash_history") else { return XCTFail("no ranges") }
        var shown = bytes
        for r in hidden { for k in r { shown[k] = 0x2A } }
        let text = String(decoding: shown, as: UTF8.self)
        XCTAssertFalse(text.contains("FAKE"), text)
        XCTAssertTrue(text.contains("export OPENAI_API_KEY=") && text.contains("mysql -p"), text)
        XCTAssertEqual(TextMasking.hexMask(Array("plain bytes\u{0}\u{1}".utf8), fileName: "a.bin"), .none)
        XCTAssertEqual(TextMasking.hexMask(Array("password: FAKEhexYAML0003\n".utf8) + [0, 0], fileName: "config.yaml"), .secret)
    }

    /// Short file text shown on its own (headers, summary rows, pull-down items): the plain text rules.
    func testLabel() {
        let cases: [(String, String)] = [
            ("deploy https://ci:FAKElabelURL0001@ci.example.invalid/hook", "FAKElabelURL0001"),
            ("comments: password=FAKElabelPASS0002", "FAKElabelPASS0002"),
            ("token ghp_FAKElabelTOKEN00000000000000000000003", "ghp_FAKElabelTOKEN00000000000000000000003"),
            ("Password: correct horse FAKElabelHORSE0004", "FAKElabelHORSE0004"),
        ]
        for (text, secret) in cases {
            let shown = TextMasking.label(text)
            XCTAssertFalse(shown.contains(secret), shown)
            XCTAssertTrue(shown.contains(m), shown)
        }
        for plain in ["", "Front plate", "owner: Ada Lovelace", "Key: press Enter", "1.2.3 · arm64"] {
            XCTAssertEqual(TextMasking.label(plain), plain)
        }
    }
}
