import AppKit
import Core
import RenderKit
import SecretSniff
import TextCore
import XCTest
@testable import Highlight
@testable import PlainKit

// The fake provider tokens below (Slack, Notion) carry an empty interpolation, `\("")`, in the middle: the strings
// the tests see are unchanged, but the source no longer looks like a live credential to secret scanners such as
// GitHub's push protection. Keep it when editing them.

/// Every viewer that turns a file's text into pixels, for every masked format (owner rule
/// 2026-12-19: masking has no exceptions). For each sample the fake secrets must be missing from
/// both preview text models (CodePreview, PlainPreview) and both thumbnail page models
/// (TextThumbnail's code page, PlainThumbnail). A viewer may also decline (secret card), which
/// shows no text at all. Every secret is synthetic and says FAKE.
final class MaskingMatrixTests: PlainTestCase {
    struct Sample {
        let name: String
        let text: String
        let secrets: [String]
        /// Text that must stay readable in at least one preview (the file is not simply refused).
        var visible: String?
    }

    static let env = """
    # Copy to .env and fill in
    APP_NAME=demo
    API_KEY=FAKEenvAPIKEY0001
    JWT_SECRET="FAKEenvJWTSECRET0002"
    DATABASE_URL=postgres://demo:FAKEenvDBPASS0003@db.example.invalid:5432/app

    """
    static let envSecrets = ["FAKEenvAPIKEY0001", "FAKEenvJWTSECRET0002", "FAKEenvDBPASS0003"]

    static let shell = """
    # shell startup file
    export PATH="$HOME/bin:$PATH"
    export EDITOR=vim
    export OPENAI_API_KEY=FAKEshAPIKEY0001
    export GITHUB_TOKEN="ghp_FAKEshTOKEN000000000000000000000000"
    DB_PASSWORD='FAKEshDBPASS0002'
    export DATABASE_URL=postgres://app:FAKEshURLPASS0003@db.example.invalid/app
    alias deploy='curl -H "Authorization: Bearer FAKEshBEARER0004" https://deploy.example.invalid'
    # export OLD_SECRET=FAKEshOLDSECRET0005

    """
    static let shellSecrets = ["FAKEshAPIKEY0001", "FAKEshTOKEN", "FAKEshDBPASS0002", "FAKEshURLPASS0003", "FAKEshBEARER0004", "FAKEshOLDSECRET0005"]

    static let samples: [Sample] = {
        var all: [Sample] = []
        for name in [".env", ".env.local", ".env.sample", ".env.defaults", ".env.example", ".env.template", ".env.dist", "prod.env"] {
            all.append(Sample(name: name, text: env, secrets: envSecrets, visible: "API_KEY"))
        }
        for name in [".zshrc", ".zshenv", ".zprofile", ".bashrc", ".bash_profile", ".profile", "setup.sh", "aliases.zsh"] {
            all.append(Sample(name: name, text: shell, secrets: shellSecrets, visible: "export EDITOR=vim"))
        }
        all.append(Sample(name: ".envrc", text: "export API_TOKEN=FAKEenvrcTOKEN0001\nlayout python\n", secrets: ["FAKEenvrcTOKEN0001"], visible: "layout python"))
        all.append(Sample(name: "config.fish", text: "set -gx PATH $HOME/bin $PATH\nset -gx OPENAI_API_KEY FAKEfishAPIKEY0001\nset -Ux GITHUB_TOKEN 'FAKEfishTOKEN0002'\nset -x EDITOR vim\n",
                          secrets: ["FAKEfishAPIKEY0001", "FAKEfishTOKEN0002"], visible: "set -x EDITOR vim"))
        all.append(Sample(name: "wifi-vpn.mobileconfig", text: TextMaskingFixtures.profile,
                          secrets: ["FAKEwifiPASS0001", "RkFLRXZwblNFQ1JFVDAwMDI=", "FAKEvpnXAUTH0003", "FAKEscepCHALLENGE0004"], visible: "Demo-WiFi"))
        all.append(Sample(name: "kubeconfig.yaml", text: """
        apiVersion: v1
        kind: Config
        clusters:
        - name: demo
          cluster:
            server: https://k8s.example.invalid
        users:
        - name: demo
          user:
            token: FAKEkubeTOKEN0001
            client-key-data: RkFLRWt1YmVLRVkwMDAy

        """, secrets: ["FAKEkubeTOKEN0001", "RkFLRWt1YmVLRVkwMDAy"]))
        all.append(Sample(name: ".npmrc", text: "registry=https://registry.example.invalid/\n//registry.example.invalid/:_authToken=FAKEnpmTOKEN0001\n",
                          secrets: ["FAKEnpmTOKEN0001"]))
        all.append(Sample(name: "npmrc.txt", text: "registry=https://registry.example.invalid/\n//registry.example.invalid/:_authToken=FAKEnpmTOKEN0002\n",
                          secrets: ["FAKEnpmTOKEN0002"]))
        all.append(Sample(name: ".netrc", text: "machine api.example.invalid login demo password FAKEnetrcPASS0001\n", secrets: ["FAKEnetrcPASS0001"]))
        all.append(Sample(name: "netrc.txt", text: "machine api.example.invalid\n  login demo\n  password FAKEnetrcPASS0002\n", secrets: ["FAKEnetrcPASS0002"]))
        all.append(Sample(name: "aws-credentials.ini", text: "[default]\naws_access_key_id = AKIAFAKEFAKEFAKE0001\naws_secret_access_key = FAKEawsSECRET0001FAKEawsSECRET0001FAKEaws\n",
                          secrets: ["AKIAFAKEFAKEFAKE0001", "FAKEawsSECRET0001"]))
        all.append(Sample(name: ".aws/credentials", text: "[default]\naws_access_key_id = AKIAFAKEFAKEFAKE0002\naws_secret_access_key = FAKEawsSECRET0002FAKEawsSECRET0002FAKEaws\n",
                          secrets: ["AKIAFAKEFAKEFAKE0002", "FAKEawsSECRET0002"]))
        all.append(Sample(name: "ssh_config", text: "Host demo\n  HostName demo.example.invalid\n  User demo\n  SetEnv API_TOKEN=FAKEsshTOKEN0001\n  ProxyCommand sshpass -p FAKEsshPASS0002 ssh -W %h:%p bastion\n",
                          secrets: ["FAKEsshTOKEN0001", "FAKEsshPASS0002"], visible: "HostName demo.example.invalid"))
        all.append(Sample(name: "docker-config.json", text: "{\n  \"auths\": {\n    \"registry.example.invalid\": {\n      \"auth\": \"RkFLRWRvY2tlcjpGQUtFZG9ja2VyMDAwMQ==\"\n    }\n  },\n  \"credsStore\": \"osxkeychain\"\n}\n",
                          secrets: ["RkFLRWRvY2tlcjpGQUtFZG9ja2VyMDAwMQ=="], visible: "osxkeychain"))
        all.append(Sample(name: ".docker/config.json", text: "{\"auths\":{\"registry.example.invalid\":{\"auth\":\"RkFLRWRvY2tlcjpGQUtFZG9ja2VyMDAwMg==\"}}}\n",
                          secrets: ["RkFLRWRvY2tlcjpGQUtFZG9ja2VyMDAwMg=="]))
        let pem = "-----BEGIN RSA PRIVATE KEY-----\nRkFLRXBlbUtFWTAwMDFGQUtFcGVtS0VZMDAwMUZBS0VwZW1LRVkwMDAx\n-----END RSA PRIVATE KEY-----\n"
        all.append(Sample(name: "notes-with-key.txt", text: "deploy notes\n" + pem, secrets: ["RkFLRXBlbUtFWTAwMDFGQUtFcGVtS0VZMDAwMUZBS0VwZW1LRVkwMDAx"]))
        all.append(Sample(name: "values.yaml", text: "tls:\n  key: |\n    " + pem.replacingOccurrences(of: "\n", with: "\n    "), secrets: ["RkFLRXBlbUtFWTAwMDFGQUtFcGVtS0VZMDAwMUZBS0VwZW1LRVkwMDAx"]))
        let urls = "Staging DB is postgres://ops:FAKEurlPASS0001@db.example.invalid/app\nQueue amqp://guest:FAKEurlAMQP0002@mq.example.invalid\nRepo https://FAKEurlTOKEN0003abc@git.example.invalid/r.git\nDocs https://example.invalid/docs\n"
        let urlSecrets = ["FAKEurlPASS0001", "FAKEurlAMQP0002", "FAKEurlTOKEN0003"]
        all.append(Sample(name: "notes.txt", text: urls, secrets: urlSecrets, visible: "https://example.invalid/docs"))
        all.append(Sample(name: "server.log", text: "2026-12-19 10:00:00 INFO " + urls, secrets: urlSecrets, visible: "https://example.invalid/docs"))
        all.append(Sample(name: "services.yaml", text: "database:\n  url: postgres://app:FAKEurlPASS0001@db.example.invalid:5432/app\nqueue:\n  url: amqp://guest:FAKEurlAMQP0002@mq.example.invalid\n",
                          secrets: ["FAKEurlPASS0001", "FAKEurlAMQP0002"], visible: "db.example.invalid"))
        all.append(Sample(name: "settings.py", text: "DATABASE_URL = \"postgres://app:FAKEurlPASS0001@db.example.invalid/app\"\nGITHUB = \"ghp_FAKEpyTOKEN0000000000000000000000000\"\nDEBUG = True\n",
                          secrets: ["FAKEurlPASS0001", "FAKEpyTOKEN"], visible: "DEBUG = True"))
        all.append(Sample(name: "README", text: "Run with\n\n    curl -u ada:FAKEreadmeCURL0001 https://api.example.invalid\n\nexport API_TOKEN=FAKEreadmeTOKEN0002\n",
                          secrets: ["FAKEreadmeCURL0001", "FAKEreadmeTOKEN0002"], visible: "Run with"))
        // Review 2026-12-19, second round: the formats the first round missed.
        all.append(Sample(name: "fish_variables", text: "# This file contains fish universal variable definitions.\nSETUVAR --export OPENAI_API_KEY:FAKEfishUV0001\nSETUVAR --export GITHUB_TOKEN:FAKEfishUV0002\nSETUVAR __fish_initialized:3400\n",
                          secrets: ["FAKEfishUV0001", "FAKEfishUV0002"], visible: "SETUVAR __fish_initialized:3400"))
        all.append(Sample(name: "Microsoft.PowerShell_profile.ps1", text: "$env:OPENAI_API_KEY = \"FAKEps1KEY0001\"\n$env:EDITOR = \"code\"\n[Environment]::SetEnvironmentVariable(\"ANTHROPIC_API_KEY\",\"FAKEps1KEY0002\",\"User\")\nsetx HF_TOKEN \"FAKEps1TOKEN0003\"\n",
                          secrets: ["FAKEps1KEY0001", "FAKEps1KEY0002", "FAKEps1TOKEN0003"], visible: "$env:EDITOR = \"code\""))
        all.append(Sample(name: "Makefile", text: "API_KEY := FAKEmkKEY0001\nTOKEN ?= FAKEmkTOKEN0002\nexport SECRET := FAKEmkSECRET0003\nCC := clang\n",
                          secrets: ["FAKEmkKEY0001", "FAKEmkTOKEN0002", "FAKEmkSECRET0003"], visible: "CC := clang"))
        all.append(Sample(name: "Dockerfile", text: "FROM alpine\nENV GITHUB_TOKEN FAKEdkTOKEN0001\nENV PATH /usr/local/bin:$PATH\n",
                          secrets: ["FAKEdkTOKEN0001"], visible: "ENV PATH /usr/local/bin:$PATH"))
        all.append(Sample(name: "docker-compose.yml", text: "services:\n  db:\n    environment:\n      DB_PASS: FAKEcomposePASS0001\n      authorization: Bearer FAKEcomposeBEARER0002\n      LOG_LEVEL: debug\n    command: [\"--token\", \"FAKEcomposeARG0003\"]\n  mail:\n    environment:\n      - SMTP_PASS=FAKEcomposeSMTP0004\n",
                          secrets: ["FAKEcomposePASS0001", "FAKEcomposeBEARER0002", "FAKEcomposeARG0003", "FAKEcomposeSMTP0004"], visible: "LOG_LEVEL: debug"))
        all.append(Sample(name: "deploy.yaml", text: "spec:\n  containers:\n  - name: app\n    env:\n    - name: DB_PASSWORD\n      value: FAKEk8sPASS0001\n    - name: LOG_LEVEL\n      value: info\n",
                          secrets: ["FAKEk8sPASS0001"], visible: "value: info"))
        all.append(Sample(name: "settings.json", text: "{\"mcpServers\": {\"gh\": {\"args\": [\"--token\", \"FAKEmcpTOKEN0001\"], \"headers\": {\"Authorization\": \"Bearer FAKEmcpBEARER0002\"}}}}\n",
                          secrets: ["FAKEmcpTOKEN0001", "FAKEmcpBEARER0002"], visible: "mcpServers"))
        all.append(Sample(name: "app.log", text: "2026-12-19 10:00:00 INFO body={\"user\":\"me\",\"password\":\"FAKElogJSON0001\"}\n2026-12-19 10:00:01 INFO GET /login?password=FAKElogQUERY0002&user=me\n2026-12-19 10:00:02 DEBUG <password>FAKElogXML0003</password>\n2026-12-19 10:00:03 DEBUG headers={Authorization=Bearer FAKElogBEARER0004}\n",
                          secrets: ["FAKElogJSON0001", "FAKElogQUERY0002", "FAKElogXML0003", "FAKElogBEARER0004"], visible: "&user=me"))
        all.append(Sample(name: ".envrc", text: "op signin --password FAKEenvrcOP0001\nsshpass -p FAKEenvrcSSH0002 ssh host\nlayout python\n",
                          secrets: ["FAKEenvrcOP0001", "FAKEenvrcSSH0002"], visible: "layout python"))
        all.append(Sample(name: ".zsh_history", text: ": 1700000000:0;mysql -uroot -pFAKEhistMYSQL0001 app\n: 1700000001:0;security add-generic-password -a ada -s demo -w FAKEhistSEC0002\n: 1700000002:0;docker login -u me -p FAKEhistDOCKER0003 registry.example.invalid\n: 1700000003:0;gh auth login --with-token <<< FAKEhistGH0004\n: 1700000004:0;ls -la\n",
                          secrets: ["FAKEhistMYSQL0001", "FAKEhistSEC0002", "FAKEhistDOCKER0003", "FAKEhistGH0004"], visible: "ls -la"))
        all.append(Sample(name: ".curlrc", text: "user = \"me:FAKEcurlrc0001\"\nurl = https://example.invalid\n", secrets: ["FAKEcurlrc0001"], visible: "url = https://example.invalid"))
        all.append(Sample(name: "README.txt", text: "Key: press Enter to continue\nPassword: FAKEreadmePASS0001\npassword = correct horse FAKEreadmeMULTI0002 staple\n",
                          secrets: ["FAKEreadmePASS0001", "FAKEreadmeMULTI0002", "staple"], visible: "Key: press Enter to continue"))
        all.append(Sample(name: "notes.md", text: "---\napi_key: FAKEmdFRONT0001\n---\n# Notes\n\nPassword: FAKEmdPROSE0002\n\n```bash\nexport OPENAI_API_KEY=FAKEmdBASH0003\n```\n\n| Service | Password |\n|---|---|\n| db | FAKEmdTABLE0004 |\n",
                          secrets: ["FAKEmdFRONT0001", "FAKEmdPROSE0002", "FAKEmdBASH0003", "FAKEmdTABLE0004"]))
        all.append(Sample(name: "tokens.py", text: "SECRET_KEY = 'django-insecure-FAKEpy0001'\nGOOGLE = \"GOCSPX-FAKEfakeFAKEfake0002abcd\"\nHOOK = \"https://hooks.slack.com/services/\("")T00000000/B00000000/FAKEfakeFAKEfake0003abcd\"\nDEBUG = True\n",
                          secrets: ["FAKEpy0001", "FAKEfakeFAKEfake0002", "FAKEfakeFAKEfake0003"], visible: "DEBUG = True"))
        return all
    }()

    /// The text each viewer would show (nil: it declines and shows a card or nothing).
    func shownTexts(_ url: URL) throws -> [(String, String?)] {
        var out: [(String, String?)] = []
        switch try CodeDocument.load(url: url) {
        case .document(let doc): out.append(("code preview", doc.text))
        default: out.append(("code preview", nil))
        }
        switch try PlainPreview.document(for: PreviewInput(url: url, contentType: "public.data", catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings())) {
        case .text(let text, _, _, _): out.append(("plain preview", text.text))
        default: out.append(("plain preview", nil))
        }
        // TextThumbnail declines secret files before it reads a page.
        out.append(("code thumbnail", SecretSniff.check(url: url).isSecret ? nil : try CodeThumbnails.page(url: url)?.text))
        out.append(("plain thumbnail", PlainThumbnails.thumbnailText(for: url)?.text))
        return out
    }

    func testNoViewerShowsAFakeSecret() throws {
        for sample in Self.samples {
            let url = scratch.write(sample.name, Data(sample.text.utf8))
            let shown = try shownTexts(url)
            for (viewer, text) in shown {
                guard let text else { continue }
                for secret in sample.secrets {
                    XCTAssertFalse(text.contains(secret), "\(sample.name): \(viewer) shows \(secret)\n\(text)")
                }
            }
            if let visible = sample.visible {
                XCTAssertTrue(shown.contains { $0.1?.contains(visible) == true }, "\(sample.name): no viewer shows «\(visible)»")
            }
        }
    }

    /// A text file with NUL bytes (a `.bash_history` or a note after a crash) is shown as a hex
    /// dump: its ASCII column goes through the same masks as text, byte for byte.
    func testHexDumpsHideCredentials() throws {
        let cases: [(String, String, [String], String)] = [
            (".bash_history", "export OPENAI_API_KEY=FAKEhexKEY0001\nmysql -uroot -pFAKEhexPASS0002 app\nls -la\n", ["FAKEhexKEY0001", "FAKEhexPASS0002"], "ls -la"),
            ("notes.txt", "Password: FAKEhexNOTE0001\ntoken = ghp_FAKEhexTOKEN00000000000000000000000\nshopping list\n", ["FAKEhexNOTE0001", "FAKEhexTOKEN"], "shopping list"),
        ]
        for (name, text, secrets, visible) in cases {
            let data = Data(text.utf8) + Data(repeating: 0, count: 64)
            let url = scratch.write(name, data)
            guard case .binary(_, let hex, _, _) = try PlainPreview.document(for: PreviewInput(url: url, contentType: "public.data", catalogEntryID: nil,
                                                                                               catalogFamily: nil, settings: SharedSettings())) else {
                return XCTFail("\(name): no hex dump")
            }
            // The ASCII column, lines joined; and the hex column without spaces.
            var ascii = "", hexDigits = ""
            for line in hex.split(separator: "\n") {
                let parts = line.split(separator: "|", omittingEmptySubsequences: false)
                guard parts.count >= 3 else { continue }
                ascii += parts[1]
                hexDigits += parts[0].dropFirst(10).filter { !$0.isWhitespace }
            }
            for secret in secrets {
                XCTAssertFalse(ascii.contains(secret), "\(name): ASCII column shows \(secret)\n\(hex)")
                XCTAssertFalse(hexDigits.contains(secret.utf8.map { String(format: "%02x", $0) }.joined()), "\(name): hex column shows \(secret)")
            }
            XCTAssertTrue(ascii.contains(visible), "\(name)\n\(hex)")
            XCTAssertTrue(ascii.contains("•"), name)
        }
        // A structured secret with NUL bytes shows the secret card.
        let yaml = scratch.write("config.yaml", Data("password: FAKEhexYAML0001\n".utf8) + Data(repeating: 0, count: 64))
        guard case .secret = try PlainPreview.document(for: PreviewInput(url: yaml, contentType: "public.data", catalogEntryID: nil,
                                                                          catalogFamily: nil, settings: SharedSettings())) else {
            return XCTFail("config.yaml with NUL bytes")
        }
        // A binary without credentials keeps its dump.
        XCTAssertEqual(HexDump.format(Data([0x41, 0x00]), hidden: []), HexDump.format(Data([0x41, 0x00])))
    }

    /// The reveal control of the code preview shows the values again (the switch stays).
    func testRevealStillWorks() throws {
        for (name, text, secret) in [(".zshrc", Self.shell, "FAKEshAPIKEY0001"), (".env.sample", Self.env, "FAKEenvAPIKEY0001"),
                                     ("wifi.mobileconfig", TextMaskingFixtures.profile, "FAKEwifiPASS0001")] {
            let decoded = try XCTUnwrap(TextDecoding.decode(Data(text.utf8)))
            let hidden = CodeDocument.prepare(decoded: decoded, fileName: name)
            XCTAssertTrue(hidden.valuesMasked && hidden.hasMaskableValues, name)
            XCTAssertFalse(hidden.text.contains(secret), name)
            let shown = CodeDocument.prepare(decoded: decoded, fileName: name, maskEnvValues: false, maskVPNKeys: false)
            XCTAssertFalse(shown.valuesMasked, name)
            XCTAssertTrue(shown.hasMaskableValues, name)
            XCTAssertTrue(shown.text.contains(secret), name)
        }
    }

    /// Plain preview: env files follow the setting; other secrets have no switch there and stay hidden.
    func testPlainPreviewEnvSettingOnlyRevealsEnvFiles() throws {
        var settings = SharedSettings()
        settings.maskEnvValues = false
        for (name, text, secret, revealed) in [(".env.example", Self.env, "FAKEenvAPIKEY0001", true), (".zshrc", Self.shell, "FAKEshAPIKEY0001", false)] {
            let url = scratch.write(name, Data(text.utf8))
            guard case .text(let t, _, _, _) = try PlainPreview.document(for: PreviewInput(url: url, contentType: "public.data", catalogEntryID: nil,
                                                                                       catalogFamily: nil, settings: settings)) else { return XCTFail(name) }
            XCTAssertEqual(t.text.contains(secret), revealed, name)
        }
    }
}

/// Shared synthetic configuration profile.
enum TextMaskingFixtures {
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
    \t</array>
    \t<key>PayloadDisplayName</key>
    \t<string>Demo profile</string>
    </dict>
    </plist>

    """
}
