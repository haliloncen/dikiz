import Core
import RenderKit
import XCTest
@testable import DataKit

/// The property list thumbnail (TextThumbnail draws `DataThumbnails.propertyListText`): Apple's text
/// thumbnail showed a LaunchAgent's `API_TOKEN` and `DB_PASSWORD` (build 5, 2026-12-19), Dikiz's must not.
/// Values are synthetic.
final class PlistThumbnailTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    static let secrets = ["FAKEapiTOKEN0123456789abcdefXYZ", "FAKEdbPASS0001", "FAKEurlPASS02", "FAKEnestedPASS03",
                          Data("FAKEkeyBYTES".utf8).base64EncodedString()]

    /// A LaunchAgent with secrets in its environment, a URL password and a secret dictionary.
    static let launchAgent: [String: Any] = [
        "Label": "works.halil.example.agent",
        "ProgramArguments": ["/usr/local/bin/example-agent", "--verbose"],
        "RunAtLoad": true,
        "EnvironmentVariables": [
            "API_TOKEN": "FAKEapiTOKEN0123456789abcdefXYZ",
            "DB_PASSWORD": "FAKEdbPASS0001",
            "DATABASE_URL": "postgres://agent:FAKEurlPASS02@db.example.invalid:5432/app",
            "LOG_LEVEL": "info",
        ],
        "Secrets": ["Nested": "FAKEnestedPASS03"],
        "PrivateKey": Data("FAKEkeyBYTES".utf8),
    ]

    func agentFile(_ name: String, format: PropertyListSerialization.PropertyListFormat) throws -> URL {
        try tempFile(name, PropertyListSerialization.data(fromPropertyList: Self.launchAgent, format: format, options: 0))
    }

    func assertMasked(_ text: String, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        for s in Self.secrets { XCTAssertFalse(text.contains(s), "\(label) shows \(s):\n\(text)", file: file, line: line) }
        XCTAssertTrue(text.contains(Masking.mask), "\(label) masks nothing:\n\(text)", file: file, line: line)
        // The rest stays readable: keys, harmless values, the plist itself.
        for shown in ["<key>API_TOKEN</key>", "<key>DB_PASSWORD</key>", "LOG_LEVEL", "<string>info</string>",
                      "works.halil.example.agent", "db.example.invalid", "<plist"] {
            XCTAssertTrue(text.contains(shown), "\(label) lost \(shown):\n\(text)", file: file, line: line)
        }
    }

    func testLaunchAgentThumbnailTextIsMasked() throws {
        for (name, format) in [("works.halil.example.agent.plist", PropertyListSerialization.PropertyListFormat.xml),
                               ("binary.agent.plist", .binary)] {
            let url = try agentFile(name, format: format)
            let text = try XCTUnwrap(DataThumbnails.propertyListText(for: thumbnailInput(url)), name)
            assertMasked(text, name)
        }
        // The Xcode subtypes go the same way (they are XML property lists).
        let ent = try agentFile("App.entitlements", format: .xml)
        assertMasked(try XCTUnwrap(DataThumbnails.propertyListText(for: thumbnailInput(ent))), "entitlements")
        // A .plist name is enough, whatever the type: the content type alone works too.
        let noExt = try agentFile("agent", format: .binary)
        let input = ThumbnailInput(url: noExt, maximumSize: CGSize(width: 256, height: 256), scale: 2, contentType: "com.apple.binary-property-list")
        assertMasked(try XCTUnwrap(DataThumbnails.propertyListText(for: input)), "binary without extension")
    }

    /// The preview's Tree tab (`PlistTreeBuilder`, what `DataPreview` loads for a property list) hides the same
    /// values as the source tab and the thumbnail: secret keys, and the password inside `DATABASE_URL`, whose
    /// key is harmless (it showed in build 6). The URL's other parts stay readable.
    func testLaunchAgentTreeIsMasked() throws {
        for (name, format) in [("works.halil.example.agent.plist", PropertyListSerialization.PropertyListFormat.xml),
                               ("binary.agent.plist", .binary)] {
            let doc = try PlistTreeBuilder.load(try agentFile(name, format: format))
            var tree = ""
            doc.root.dump(into: &tree)
            for s in Self.secrets { XCTAssertFalse(tree.contains(s), "\(name) tree shows \(s):\n\(tree)") }
            for shown in ["API_TOKEN", "DB_PASSWORD", "LOG_LEVEL", "info", "works.halil.example.agent", "postgres://agent:", "@db.example.invalid:5432/app"] {
                XCTAssertTrue(tree.contains(shown), "\(name) tree lost \(shown):\n\(tree)")
            }
            let url = try XCTUnwrap(doc.root.find(["EnvironmentVariables", "DATABASE_URL"]), name)
            XCTAssertTrue(url.value.contains(Masking.mask), "\(name): \(url.value)")
            XCTAssertTrue(url.masked, "\(name): drawn as masked")
            XCTAssertFalse(try XCTUnwrap(doc.root.find(["EnvironmentVariables", "LOG_LEVEL"])).masked, name)
            if let source = doc.xmlSource { for s in Self.secrets { XCTAssertFalse(source.contains(s), "\(name) source shows \(s)") } }
        }
    }

    /// The thumbnail draws: a page of the masked text, and nothing for the data tables' fallback.
    func testLaunchAgentThumbnailDraws() throws {
        let url = try agentFile("works.halil.example.agent.plist", format: .xml)
        let text = try XCTUnwrap(DataThumbnails.propertyListText(for: thumbnailInput(url)))
        XCTAssertLessThanOrEqual(text.split(separator: "\n", omittingEmptySubsequences: false).count, Limits.thumbnailTextLines)
        // DataKit's own hook still declines: TextThumbnail draws property lists as code (no plain-text fallback).
        XCTAssertNil(try DataThumbnails.drawing(for: thumbnailInput(url)))
    }

    func testFixturesAndDeclines() throws {
        for name in ["Info.plist", "binary.plist", "openstep.plist", "App.entitlements", "keyed.plist"] {
            let text = try XCTUnwrap(DataThumbnails.propertyListText(for: thumbnailInput(fixture(name))), name)
            XCTAssertTrue(text.contains("<plist") || text.contains("<?xml"), "\(name): \(text.prefix(200))")
            XCTAssertFalse(text.contains("\t"), name)
            XCTAssertTrue(text.split(separator: "\n").allSatisfy { $0.count <= DataThumbnails.plistLineChars }, name)
        }
        // Not property lists, broken ones and empty ones: no text (the thumbnail declines).
        for name in ["people.csv", "broken.plist", "single.torrent"] {
            XCTAssertNil(DataThumbnails.propertyListText(for: thumbnailInput(fixture(name))), name)
        }
        XCTAssertNil(DataThumbnails.propertyListText(for: thumbnailInput(try tempFile("empty.plist", Data()))))
        // Shared-reference bomb: no XML source (expanding it would not end), so no thumbnail.
        let started = Date()
        XCTAssertNil(DataThumbnails.propertyListText(for: thumbnailInput(try tempFile("bomb.plist", HostileInputTests.sharedReferences(levels: 30)))))
        XCTAssertLessThan(Date().timeIntervalSince(started), Limits.thumbnailBudget)
        // A private key the mask leaves in the text: declined, like a code thumbnail.
        let pem = "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZWQyNTUxOQAAACBGQUtF\n-----END OPENSSH PRIVATE KEY-----\n"
        let keyed = try tempFile("key.plist", PropertyListSerialization.data(fromPropertyList: ["Note": pem], format: .xml, options: 0))
        if let text = DataThumbnails.propertyListText(for: thumbnailInput(keyed)) {
            XCTAssertFalse(text.contains("b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQ"), text)
        }
    }
}
