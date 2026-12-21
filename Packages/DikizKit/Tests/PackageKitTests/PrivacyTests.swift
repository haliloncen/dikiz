import SecretSniff
import XCTest
@testable import PackageKit

/// Keys, passwords and tokens inside the files we describe never reach the report. One case per
/// place that shows text. Every "secret" is made up and written to a temporary folder.
final class PrivacyTests: PackageTestCase {
    private let hidden = "Content hidden: looks like a secret key."

    private func text(_ url: URL, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let t = try PackageInspector.inspect(url: url).report.plainText
        XCTAssertFalse(t.contains("MIIBOgIBAAJBAKj34"), "key shown", file: file, line: line)
        return t
    }

    /// Filler that pushes a key past the first 16 KB, SecretSniff's window.
    private func padded(_ comment: String, _ bytes: Int) -> String {
        String(repeating: comment + String(repeating: "x", count: 60) + "\n", count: bytes / (comment.utf8.count + 61) + 1)
    }

    func testKeyAnywhereInWat() throws {
        let box = try Sandbox()
        for at in [0, 16_300, 20_000, 33_000, 60_000] {
            let wat = try box.file("leak\(at).wat", Data(((at == 0 ? "" : padded(";; ", at)) + Make.fakeKey + "(module)\n").utf8))
            XCTAssertTrue(try text(wat).contains(hidden), "key at \(at)")
            // The thumbnail card reads the same 64 KB: no card for a file holding a key.
            XCTAssertNil(try PackageThumbnails.drawing(for: .init(url: wat, maximumSize: CGSize(width: 128, height: 128), scale: 1, contentType: nil)), "key at \(at)")
        }
        let clean = try box.file("clean.wat", Data((padded(";; ", 30_000) + "(module)\n").utf8))
        XCTAssertFalse(try text(clean).contains(hidden))
        let summary = DevInspector.WatSummary("(module $calc\n (type $t (func (param i32)))\n (type $u (func))\n (import \"env\" \"log\" (func $log (type $t)))\n"
                                              + " (func $add (type $u)) (func $sub)\n (export \"add\" (func $add))\n (export \"sub\" (func $sub)))")
        XCTAssertEqual(summary.module, "calc")
        XCTAssertEqual(summary.facts, ["2 func", "1 import", "2 export", "add", "sub"], "imports, exports and type signatures are not definitions")
        XCTAssertEqual(summary.importedFunctions, 1)
        let inline = DevInspector.WatSummary("(module\n (memory (export \"memory\") 1)\n (func $add (export \"add\") (param i32)))")
        XCTAssertEqual(inline.functions, 1)
        XCTAssertEqual(inline.exports, ["memory", "add"])
    }

    /// The marker may lie across the border of two checked windows.
    func testKeyOnWindowBorder() {
        for shift in stride(from: -40, through: 40, by: 1) {
            let d = Data(String(repeating: "y", count: SecretSniff.sniffBytes + shift).utf8) + Data(Make.fakeKey.utf8)
            XCTAssertTrue(Secrets.containsKey(d, name: "x.txt"), "\(shift)")
        }
        XCTAssertFalse(Secrets.containsKey(Data(), name: "x.txt"))
        XCTAssertFalse(Secrets.containsKey(Data(count: SecretSniff.sniffBytes * 3), name: "x.txt"))
    }

    func testJarManifest() throws {
        let box = try Sandbox()
        for pad in [0, 20_000] {
            let body = "Manifest-Version: 1.0\n" + (pad == 0 ? "" : padded("X-Filler: ", pad)) + "Signing-Key: " + Make.fakeKey
            let jar = try box.file("key\(pad).jar", Make.zip([("META-INF/MANIFEST.MF", Data(body.utf8)), ("A.class", Data())]))
            let t = try text(jar)
            XCTAssertTrue(t.contains(hidden))
            XCTAssertFalse(t.contains("== Manifest =="))
        }
        let manifest = "Manifest-Version: 1.0\nImplementation-URL: https://deploy:s3cr3t-tok@repo.example.invalid/app\nDb-Password: hunter2\nApi-Key: abc123\nBuilt-By: ci\n"
        let t = try text(try box.file("cred.jar", Make.zip([("META-INF/MANIFEST.MF", Data(manifest.utf8)), ("A.class", Data())])))
        XCTAssertTrue(t.contains("Implementation-URL: https://•••@repo.example.invalid/app"), t)
        XCTAssertTrue(t.contains("Db-Password: •••") && t.contains("Api-Key: •••") && t.contains("Built-By: ci"), t)
        for secret in ["s3cr3t", "deploy", "hunter2", "abc123"] { XCTAssertFalse(t.contains(secret), secret) }
    }

    func testInstallerScriptsAndDistribution() throws {
        let box = try Sandbox()
        let info = Data("<pkg-info identifier=\"works.halil.dikiz.secret\" version=\"1\" auth=\"root\"><scripts><postinstall file=\"./postinstall\"/></scripts></pkg-info>".utf8)
        let script = "#!/bin/sh\ncat > /tmp/k <<E\n" + Make.fakeKey + "E\n"
        let pkg = try box.file("script.pkg", Make.xar([("PackageInfo", info), ("Scripts", Make.cpio([("./postinstall", Data(script.utf8)), ("./ok.sh", Data("curl https://ci:tok-77@host.invalid/x\n".utf8))]))]))
        var t = try text(pkg)
        XCTAssertTrue(t.contains("== Script: postinstall ==\n```\n\(hidden)"), t)
        XCTAssertTrue(t.contains("curl https://•••@host.invalid/x"), t)
        XCTAssertFalse(t.contains("tok-77"))

        for pad in [0, 12_000] {          // 12 000 two-byte characters: below the character cap, past 16 KB of bytes
            let js = String(repeating: "ş", count: pad) + "\nvar k = `" + Make.fakeKey + "`;"
            let dist = "<installer-gui-script><title>Demo</title><script><![CDATA[\(js)]]></script></installer-gui-script>"
            t = try text(try box.file("dist\(pad).pkg", Make.xar([("Distribution", Data(dist.utf8))])))
            XCTAssertTrue(t.contains("== Installer JavaScript ==\n```\n\(hidden)"), t)
        }
    }

    func testDiskImageLicenceAndVMNotes() throws {
        let box = try Sandbox()
        let dmg = try box.file("licence.dmg", Make.dmg(licence: Data(("Licence\r" + Make.fakeKey).utf8)))
        XCTAssertTrue(try text(dmg).contains("== Licence agreement ==\n```\n\(hidden)"))
        let config: [String: Any] = ["Backend": "QEMU", "Information": ["Name": "VM", "Notes": "root login\n" + Make.fakeKey], "System": ["Architecture": "aarch64"]]
        let plist = try box.file("Notes.utm/config.plist", PropertyListSerialization.data(fromPropertyList: config, format: .xml, options: 0))
        XCTAssertTrue(try text(plist.deletingLastPathComponent()).contains("== Notes ==\n```\n\(hidden)"))
    }

    /// Review 2026-12-19 (build 5): the text sections (installer scripts, the Distribution script, a
    /// .wat file's contents, VM notes, a disk image licence) hid key files only; tokens, URL passwords
    /// and sensitive assignments went through as written. They get the text viewers' masking now.
    func testTokensAndPasswordsInTextSections() throws {
        let box = try Sandbox()
        let token = "ghp_" + "FAKEpkgToken0123456789abcdefABCDEF"
        func sections(_ url: URL) throws -> String {
            try PackageInspector.inspect(url: url).report.sections.compactMap(\.text).joined(separator: "\n")
        }
        func assertHidden(_ shown: String, _ secrets: [String], file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertFalse(shown.isEmpty, "no text section", file: file, line: line)
            for s in secrets { XCTAssertFalse(shown.contains(s), "\(s) shown in\n\(shown)", file: file, line: line) }
        }

        let info = Data("<pkg-info identifier=\"works.halil.dikiz.tokens\" version=\"1\"><scripts><postinstall file=\"./postinstall\"/></scripts></pkg-info>".utf8)
        let script = "#!/bin/sh\nexport API_TOKEN=\(token)\nDB_PASSWORD=FAKEdbPass0001 ./migrate\ncurl https://deploy:FAKEcurlPass01@host.example.invalid/x\necho done\n"
        let js = "function check() { var apiKey = \"FAKEdistKey0001\"; return \"\(token)\"; }"
        let dist = "<installer-gui-script><title>Demo</title><script><![CDATA[\(js)]]></script></installer-gui-script>"
        let pkg = try box.file("tokens.pkg", Make.xar([("PackageInfo", info), ("Distribution", Data(dist.utf8)),
                                                       ("Scripts", Make.cpio([("./postinstall", Data(script.utf8))]))]))
        var shown = try sections(pkg)
        assertHidden(shown, ["FAKEpkgToken", "FAKEdbPass0001", "FAKEcurlPass01", "FAKEdistKey0001"])
        XCTAssertTrue(shown.contains("echo done") && shown.contains("function check()"), "the rest stays readable:\n\(shown)")

        let wat = try box.file("leak.wat", Data("(module $m\n (memory 1)\n (data (i32.const 0) \"https://u:FAKEwatPass0001@x.example.invalid/\")\n (data (i32.const 64) \"\(token)\")\n (func $f))\n".utf8))
        shown = try sections(wat)
        assertHidden(shown, ["FAKEwatPass0001", "FAKEpkgToken"])
        XCTAssertTrue(shown.contains("(module $m"), shown)

        let dmg = try box.file("token.dmg", Make.dmg(licence: Data("Licence\rUse the key \(token) to unlock.\r".utf8)))
        assertHidden(try sections(dmg), ["FAKEpkgToken"])
        let config: [String: Any] = ["Backend": "QEMU", "Information": ["Name": "VM", "Notes": "root password = FAKEvmPass0001\nssh https://admin:FAKEvmURL0001@vm.example.invalid"],
                                     "System": ["Architecture": "aarch64"]]
        let plist = try box.file("Tokens.utm/config.plist", PropertyListSerialization.data(fromPropertyList: config, format: .xml, options: 0))
        assertHidden(try sections(plist.deletingLastPathComponent()), ["FAKEvmPass0001", "FAKEvmURL0001"])
    }

    func testCredentialsInProjectAndBundleURLs() throws {
        let box = try Sandbox()
        let pbx = """
        // !$*UTF8*$!
        { archiveVersion = 1; objectVersion = 77; rootObject = P; objects = {
        R = {isa = XCRemoteSwiftPackageReference; repositoryURL = "https://builder:ghp_FAKE0000@git.example.invalid/team/lib.git"; requirement = {kind = branch; branch = main; }; };
        P = {isa = PBXProject; packageReferences = (R); targets = (); };
        }; }
        """
        let project = try box.file("Leak.xcodeproj/project.pbxproj", Data(pbx.utf8)).deletingLastPathComponent()
        var t = try text(project)
        XCTAssertTrue(t.contains("https://•••@git.example.invalid/team/lib.git"), t)
        XCTAssertFalse(t.contains("ghp_FAKE") || t.contains("builder"))

        let long = String(repeating: "t", count: 400)          // cut off before the "@"
        for (name, feed, shown) in [("A", "https://user:fake-token@updates.example.invalid/appcast.xml", "https://•••@updates.example.invalid/appcast.xml"),
                                    ("B", "https://user:\(long)@updates.example.invalid/appcast.xml", "https://•••@updates.example.invalid/appcast.xml"),
                                    ("C", "https://updates.example.invalid/a.xml?channel=beta&access_token=fake-token", "https://updates.example.invalid/a.xml?channel=beta&access_token=•••")] {
            let info: [String: Any] = ["CFBundleIdentifier": "a.b", "SUFeedURL": feed]
            let app = try box.file("\(name).app/Contents/Info.plist", PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0))
            t = try text(app.deletingLastPathComponent().deletingLastPathComponent())
            XCTAssertTrue(t.contains("Update feed: \(shown)\n"), t)
            XCTAssertFalse(t.contains("fake-token") || t.contains("tttt"))
        }
    }

    func testURLMasking() {
        let cases = [
            "https://github.com/a/b.git": "https://github.com/a/b.git",
            "https://x-access-token:abc@github.com/a": "https://•••@github.com/a",
            "https://tokenonly@github.com/a": "https://•••@github.com/a",
            "https://u:p@ss@host/x": "https://•••@host/x",
            "ssh://git@github.com/a": "ssh://git@github.com/a",
            "git@github.com:a/b.git": "git@github.com:a/b.git",
            "postgres://app:pw@db:5432/x and redis://:pw2@cache": "postgres://•••@db:5432/x and redis://•••@cache",
            "https://host/icon@2x.png": "https://host/icon@2x.png",
            "https://host/cb?next=https://u:p@inner/": "https://host/cb?next=https://•••@inner/",
            "https://b.example/f?X-Amz-Signature=deadbeef&x=1": "https://b.example/f?X-Amz-Signature=•••&x=1",
            "şema://kullanıcı:şifre@sunucu": "şema://•••@sunucu",
        ]
        for (i, o) in cases { XCTAssertEqual(Secrets.maskURLs(i), o); XCTAssertEqual(Fmt.clean(i), o) }
        XCTAssertEqual(Plist.summary(["url": "https://u:p@h/", "apiKey": "k", "n": 1] as [String: Any]), "{apiKey: •••, n: 1, url: https://•••@h/}")
        // The last stop, for a section built without Fmt.clean.
        var r = Report(kind: "k", title: "t")
        r.add(Report.Section("S", rows: [.init("a", "ftp://u:p@h")], items: ["ftp://u:p@h"], text: "ftp://u:p@h"))
        XCTAssertFalse(r.plainText.contains("u:p@"))
    }

    func testSensitiveNames() {
        for k in ["Db-Password", "passwd", "API_KEY", "apiKey", "clientSecret", "GitHub Token", "aws-access-key"] { XCTAssertTrue(Secrets.isSensitive(key: k), k) }
        for k in ["Main-Class", "Implementation-Version", "Created-By", "Bundle-Name", "CFBundleIdentifier"] { XCTAssertFalse(Secrets.isSensitive(key: k), k) }
    }
}
