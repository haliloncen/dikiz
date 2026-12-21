import Foundation
import XCTest
@testable import DikizHost

final class NoticesTests: XCTestCase {
    func testIdentifiesLicenceTexts() {
        XCTAssertEqual(Notices.identify("MIT License\n\nPermission is hereby granted, free of charge, to any person obtaining a copy"), ["MIT"])
        XCTAssertEqual(Notices.identify("Redistribution and use in source and binary forms, with or without\nmodification, are permitted"), ["BSD-2-Clause"])
        XCTAssertEqual(Notices.identify("Redistribution and use in source and binary forms ... Neither the name of the copyright holder"), ["BSD-3-Clause"])
        XCTAssertEqual(Notices.identify("Apache License\n Version 2.0, January 2004"), ["Apache-2.0"])
        XCTAssertEqual(Notices.identify("Permission to use, copy, modify, and/or distribute this software for any purpose with or without fee is hereby granted, provided that the above copyright notice"), ["ISC"])
        XCTAssertEqual(Notices.identify("Permission to use, copy, modify, and/or distribute this software for any purpose with or without fee is hereby granted.\nTHE SOFTWARE IS PROVIDED"), ["0BSD"])
        XCTAssertEqual(Notices.identify("This software is provided 'as-is', without any express or implied warranty."), ["Zlib"])
        XCTAssertEqual(Notices.identify("This is free and unencumbered software released into the public domain."), ["Unlicense"])
        XCTAssertEqual(Notices.identify("GNU GENERAL PUBLIC LICENSE Version 3"), ["GPL"])
        XCTAssertEqual(Notices.identify("GNU LESSER GENERAL PUBLIC LICENSE Version 2.1 ... GNU General Public License"), ["LGPL"])
        XCTAssertEqual(Notices.identify("GNU AFFERO GENERAL PUBLIC LICENSE"), ["AGPL-3.0"])
        XCTAssertEqual(Notices.identify("Mozilla Public License Version 2.0"), ["MPL-2.0"])
        XCTAssertEqual(Notices.identify("All rights reserved."), [])
        XCTAssertEqual(Notices.identify("Redistribution and use in source and binary forms\n\nPermission is hereby granted, free of charge"), ["BSD-2-Clause", "MIT"])
    }

    /// The real texts name each other: GPLv2 and GPLv3 recommend the Lesser GPL, which refers to the GPL.
    func testGNULicencesAreToldApartInTheirFullTexts() throws {
        for (file, id) in [("gpl-2.0", "GPL"), ("gpl-3.0", "GPL"), ("lgpl-2.1", "LGPL"), ("lgpl-3.0", "LGPL")] {
            let text = try String(contentsOf: fixture("licences/\(file).txt"), encoding: .utf8)
            XCTAssertGreaterThan(text.count, 7_000, file)
            XCTAssertEqual(Notices.identify(text), [id], file)
        }
        XCTAssertEqual(Notices.identify("This file is licensed under the GNU General Public License."), ["GPL"], "a mention counts when there is no title")
        XCTAssertEqual(Notices.identify("Licensed under GPLv2 or later"), ["GPL"])
        XCTAssertEqual(Notices.identify("SPDX-License-Identifier: LGPL-2.1-only"), ["LGPL"])
    }

    func testLicenceFileNames() {
        typealias F = Notices.LicenceFile
        for n in ["LICENSE", "LICENSE.txt", "Licence.md", "COPYING", "NOTICE", "UNLICENSE", "LICENSE-MIT", "LICENSE-APACHE-2.0.txt",
                  "COPYING.LESSER", "COPYING.LGPLv2.1", "THIRD_PARTY_NOTICES.txt", "ThirdPartyNotices.txt"] {
            XCTAssertEqual(F(fileName: n), .folder, n)
        }
        for (n, asset) in [("katex.LICENSE.txt", "katex"), ("katex.LICENSE", "katex"), ("katex.LICENSE.md", "katex"), ("katex-LICENSE", "katex"),
                           ("LICENSE.katex", "katex"), ("LICENSE-libarchive.txt", "libarchive"), ("mermaid.THIRD_PARTY_NOTICES.txt", "mermaid"),
                           ("highlight.js.LICENSE", "highlight.js")] {
            XCTAssertEqual(F(fileName: n), .asset(asset), n)
        }
        for n in ["README.txt", "Notices.swift", "license-checker.js", "katex.min.js", "licences.json", "VERSION", ""] { XCTAssertNil(F(fileName: n), n) }
    }

    func testGeneratesFromASyntheticPackageTree() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notices-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        func write(_ rel: String, _ text: String) throws {
            let u = root.appendingPathComponent(rel)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: u, atomically: true, encoding: .utf8)
        }
        try write("Package.resolved", """
        {"pins":[{"identity":"good","kind":"remoteSourceControl","location":"https://example.com/org/Good.git","state":{"revision":"abc","version":"1.2.3"}},
                 {"identity":"bad","kind":"remoteSourceControl","location":"https://example.com/org/bad","state":{"revision":"0123456789abcdef0123"}}],"version":3}
        """)
        try write(".build/checkouts/Good/LICENSE", "Permission is hereby granted, free of charge, to any person")
        try write(".build/checkouts/Good/NOTICE", "Good includes nothing else.")
        try write(".build/checkouts/bad/COPYING", "GNU GENERAL PUBLIC LICENSE")
        try write("Sources/MarkdownCore/Resources/katex/LICENSE", "Permission is hereby granted, free of charge")
        try write("Sources/MarkdownCore/Resources/katex/VERSION", "0.16.9\n")
        try write("Sources/MarkdownCore/Resources/README.txt", "not a licence")
        let file = try Notices.generate(packageRoot: root)
        XCTAssertEqual(file.entries.map(\.name), ["bad", "Good", "katex"])
        let good = try XCTUnwrap(file.entries.first { $0.name == "Good" })
        XCTAssertEqual(good.version, "1.2.3")
        XCTAssertEqual(good.licence, "MIT")
        XCTAssertTrue(good.allowed)
        XCTAssertTrue(good.text.contains("Good includes nothing else."), "NOTICE appended")
        let bad = try XCTUnwrap(file.entries.first { $0.name == "bad" })
        XCTAssertEqual(bad.version, "0123456789ab")
        XCTAssertFalse(bad.allowed)
        let katex = try XCTUnwrap(file.entries.first { $0.name == "katex" })
        XCTAssertEqual(katex.version, "0.16.9")
        XCTAssertEqual(katex.source, "Packages/DikizKit/Sources/MarkdownCore/Resources/katex")
        // Round trip and plain text.
        XCTAssertEqual(Notices.decode(Data(Notices.encode(file).utf8)), file)
        XCTAssertTrue(Notices.plainText(file).contains("Licence: MIT"))

        try fm.removeItem(at: root.appendingPathComponent(".build/checkouts/bad"))
        XCTAssertThrowsError(try Notices.generate(packageRoot: root))
        XCTAssertThrowsError(try Notices.generate(packageRoot: root.appendingPathComponent("missing")))
    }

    static let mit = "Permission is hereby granted, free of charge, to any person"
    static let bsd = "Redistribution and use in source and binary forms ... Neither the name of the copyright holder"

    /// A throwaway package tree with the given files.
    func tree(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notices-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for (rel, text) in files {
            let u = root.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: u, atomically: true, encoding: .utf8)
        }
        return root
    }

    static func resolved(_ pins: [(String, String)]) -> String {
        "{\"pins\":[" + pins.map { "{\"identity\":\"\($0.0)\",\"location\":\"https://example.com/\($0.0).git\",\"state\":{\"version\":\"\($0.1)\"}}" }
            .joined(separator: ",") + "],\"version\":3}"
    }

    /// The layouts the modules really use: licence files named after an asset in Resources
    /// (markdown), LICENSE.md next to vendored C sources (media), LICENSE-<name>.txt (archive).
    func testAssetAndVendoredSourceLicencesAreListed() throws {
        let root = try tree([
            "Package.resolved": Self.resolved([]),
            "Sources/MarkdownCore/Resources/katex.min.js": "js", "Sources/MarkdownCore/Resources/mermaid.min.js": "js",
            "Sources/MarkdownCore/Resources/katex.LICENSE.txt": Self.mit, "Sources/MarkdownCore/Resources/katex.VERSION": "0.19.1\n",
            "Sources/MarkdownCore/Resources/mermaid.LICENSE.txt": Self.mit,
            "Sources/MarkdownCore/Resources/mermaid.THIRD_PARTY_NOTICES.txt": "d3-sankey\n" + Self.bsd,
            "Sources/COpenEXR/LICENSE.md": Self.bsd, "Sources/COpenEXR/src/base.c": "c",
            "Sources/ContainerCoreC/LICENSE-libarchive.txt": Self.bsd,
            "Sources/DikizHost/Notices.swift": "swift", "Sources/dikiz-host-tool/ThirdParty/LICENSE": "ignored",
        ])
        let file = try Notices.generate(packageRoot: root)
        XCTAssertEqual(file.entries.map(\.name), ["COpenEXR", "katex", "libarchive", "mermaid"])
        XCTAssertEqual(file.entries.map(\.licence), ["BSD-3-Clause", "MIT", "BSD-3-Clause", "BSD-3-Clause AND MIT"])
        XCTAssertEqual(file.entries.map(\.title), ["COpenEXR", "katex 0.19.1", "libarchive", "mermaid"])
        XCTAssertTrue(file.entries[3].text.contains("d3-sankey"))
        XCTAssertEqual(try Notices.assetsWithoutLicence(packageRoot: root), [])
    }

    func testAssetsWithoutALicenceAreReported() throws {
        let root = try tree([
            "Sources/A/Resources/katex.min.js": "js", "Sources/A/Resources/katexextra.js": "js", "Sources/A/Resources/katex.LICENSE.txt": Self.mit,
            "Sources/A/Resources/fonts/katex/Main.woff2": "font",
            "Sources/B/Resources/hljs/core.js": "js", "Sources/B/Resources/hljs/LICENSE": Self.mit, "Sources/B/Resources/hljs/langs/c.js": "js",
            "Sources/C/Resources/LICENSE": Self.mit, "Sources/C/Resources/thing.wasm": "wasm", "Sources/C/Resources/own.css": "css",
            "Sources/C/Resources/data.json": "{}",
        ])
        let own = ThirdPartyComponents(ownAssets: ["C/Resources/own.css"])
        XCTAssertEqual(try Notices.assetsWithoutLicence(packageRoot: root, components: own),
                       ["A/Resources/fonts/katex/Main.woff2", "A/Resources/katexextra.js", "C/Resources/thing.wasm"],
                       "a plain LICENSE in Resources itself does not say which asset it is for")
        XCTAssertTrue(try Notices.assetsWithoutLicence(packageRoot: root).contains("C/Resources/own.css"))
    }

    func testDualLicencesNeedAnExplicitChoice() throws {
        let gpl = try String(contentsOf: fixture("licences/gpl-2.0.txt"), encoding: .utf8)
        let root = try tree(["Package.resolved": Self.resolved([("zstd", "1.6.0")]), ".build/checkouts/zstd/LICENSE": Self.bsd,
                             ".build/checkouts/zstd/COPYING": gpl])
        let strict = try Notices.generate(packageRoot: root, components: ThirdPartyComponents())
        XCTAssertEqual(strict.entries.map(\.licence), ["GPL AND BSD-3-Clause"])
        XCTAssertFalse(strict.entries[0].allowed, "nothing is chosen silently")

        let choice = ThirdPartyComponents.Choice(package: "zstd", files: ["LICENSE"], licence: "BSD-3-Clause", reason: "dual")
        let chosen = try Notices.generate(packageRoot: root, components: ThirdPartyComponents(choices: [choice]))
        XCTAssertEqual(chosen.entries.map(\.licence), ["BSD-3-Clause"])
        XCTAssertTrue(chosen.entries[0].allowed)
        XCTAssertFalse(chosen.entries[0].text.contains("GNU"), "only the chosen text is shown")

        var wrong = choice
        wrong.licence = "MIT"
        XCTAssertThrowsError(try Notices.generate(packageRoot: root, components: ThirdPartyComponents(choices: [wrong])))
        wrong.files = ["LICENSE.gone"]
        XCTAssertThrowsError(try Notices.generate(packageRoot: root, components: ThirdPartyComponents(choices: [wrong])))
    }

    func testVendoredComponentsFollowTheirPackage() throws {
        let v = ThirdPartyComponents.Vendored(name: "libyaml", version: "0.2.7", source: "https://example.com/libyaml", package: "yams",
                                              path: "Sources/CYaml", text: "libyaml.txt")
        let files = [".build/checkouts/yams/LICENSE": Self.mit, ".build/checkouts/yams/Sources/CYaml/a.c": "c", "texts/libyaml.txt": Self.mit + "\nKirill"]
        let root = try tree(files.merging(["Package.resolved": Self.resolved([("yams", "6.4.1")])]) { a, _ in a })
        let parts = ThirdPartyComponents(vendored: [v])
        let texts = root.appendingPathComponent("texts")
        let file = try Notices.generate(packageRoot: root, components: parts, textsDirectory: texts)
        XCTAssertEqual(file.entries.map(\.title), ["libyaml (in yams) 0.2.7", "yams 6.4.1"])
        XCTAssertTrue(file.entries[0].text.contains("Kirill"))

        try FileManager.default.removeItem(at: root.appendingPathComponent(".build/checkouts/yams/Sources/CYaml"))
        XCTAssertThrowsError(try Notices.generate(packageRoot: root, components: parts, textsDirectory: texts), "the list is stale")

        try Self.resolved([]).write(to: root.appendingPathComponent("Package.resolved"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try Notices.generate(packageRoot: root, components: parts, textsDirectory: texts).entries, [], "package not used")
    }

    /// components.json: every text exists and carries a licence we accept; other modules' packages
    /// (zstd, lottie-ios) are prepared before they are merged.
    func testCheckedInComponents() throws {
        let dir = SourceTree.packageRoot.appendingPathComponent(Notices.componentsPath)
        let parts = try Notices.loadComponents(in: dir)
        XCTAssertEqual(Set(parts.vendored.map(\.name)), ["libyaml", "libdivsufsort-lite", "ZIPFoundation", "EpoxyCore", "LRUCache"])
        for v in parts.vendored {
            let ids = Notices.identify(try String(contentsOf: dir.appendingPathComponent(v.text), encoding: .utf8))
            XCTAssertFalse(ids.isEmpty, v.name)
            XCTAssertTrue(ids.allSatisfy(Notices.allowList.contains), "\(v.name): \(ids)")
        }
        for c in parts.choices {
            XCTAssertTrue(Notices.allowList.contains(c.licence), c.package)
            XCTAssertFalse(c.reason.isEmpty, c.package)
        }
        let broken = try tree(["components.json": "{"])
        XCTAssertThrowsError(try Notices.loadComponents(in: broken))
    }

    /// A package the app links through project.yml (Sparkle) is listed while project.yml pins it at that exact version;
    /// another version, another URL or no pin at all fails the generator, so the list cannot go stale.
    func testLinkedPackagesFollowProjectYml() throws {
        let sparkle = ThirdPartyComponents.Linked(name: "Sparkle", version: "2.11.0", source: "https://github.com/sparkle-project/Sparkle",
                                                  text: "sparkle.txt")
        let spec = "packages:\n  DikizKit:\n    path: Packages/DikizKit\n  Sparkle:\n    url: https://github.com/sparkle-project/Sparkle\n    exactVersion: 2.11.0\n"
        let root = try tree(["Package.resolved": Self.resolved([]), "texts/sparkle.txt": Self.mit + "\nAndy Matuschak", "project.yml": spec])
        let texts = root.appendingPathComponent("texts"), yml = root.appendingPathComponent("project.yml")
        let file = try Notices.generate(packageRoot: root, components: ThirdPartyComponents(linked: [sparkle]), textsDirectory: texts, projectSpec: yml)
        XCTAssertEqual(file.entries.map(\.title), ["Sparkle 2.11.0"])
        XCTAssertEqual(file.entries.first?.licence, "MIT")
        XCTAssertTrue(file.entries.first?.text.contains("Andy Matuschak") == true)

        for other in [spec.replacingOccurrences(of: "2.11.0", with: "2.11.1"), spec.replacingOccurrences(of: "exactVersion", with: "from"),
                      spec.replacingOccurrences(of: "sparkle-project", with: "someone-else"), ""] {
            try other.write(to: yml, atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try Notices.generate(packageRoot: root, components: ThirdPartyComponents(linked: [sparkle]), textsDirectory: texts,
                                                      projectSpec: yml), other)
        }
        XCTAssertTrue(Notices.specPins("    url: \"https://x.example/p\"\n    exactVersion: \"1.2.3\"", url: "https://x.example/p", version: "1.2.3"))
        XCTAssertFalse(Notices.specPins("    url: https://x.example/p\n    exactVersion: 1.2.30\n", url: "https://x.example/p", version: "1.2.3"))
        XCTAssertFalse(Notices.specPins("    url: https://x.example/p/more\n    exactVersion: 1.2.3\n", url: "https://x.example/p", version: "1.2.3"))
    }

    /// Sparkle, the app's updater, is in the notices with its own licence text (MIT, with the licences of what it
    /// embeds), pinned as project.yml pins it.
    func testSparkleIsInTheNotices() throws {
        let dir = SourceTree.packageRoot.appendingPathComponent(Notices.componentsPath)
        let parts = try Notices.loadComponents(in: dir)
        XCTAssertEqual(parts.linked.map(\.name), ["Sparkle"])
        let sparkle = try XCTUnwrap(parts.linked.first)
        let ids = Notices.identify(try String(contentsOf: dir.appendingPathComponent(sparkle.text), encoding: .utf8))
        XCTAssertEqual(ids, ["BSD-2-Clause", "MIT", "Zlib"], "Sparkle under MIT, bsdiff under BSD-2-Clause, ed25519 under zlib")
        XCTAssertTrue(ids.allSatisfy(Notices.allowList.contains), "\(ids)")
        let spec = try String(contentsOf: SourceTree.repoRoot.appendingPathComponent("project.yml"), encoding: .utf8)
        XCTAssertTrue(Notices.specPins(spec, url: sparkle.source, version: sparkle.version))
        let committed = try Data(contentsOf: SourceTree.appSources.appendingPathComponent("Resources/\(Notices.fileName)"))
        let entry = try XCTUnwrap(try JSONDecoder().decode(NoticesFile.self, from: committed).entries.first { $0.name == "Sparkle" })
        XCTAssertEqual(entry.version, sparkle.version)
        XCTAssertTrue(entry.allowed)
    }

    /// The committed notices file matches Package.resolved + checkouts + bundled assets, and every
    /// licence is on the allow list. Stale after adding a dependency: `swift run dikiz-host-tool notices`.
    func testCommittedNoticesAreCurrentAndAllowed() throws {
        let checkouts = SourceTree.packageRoot.appendingPathComponent(".build/checkouts")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: checkouts.path), "no checkouts (run swift package resolve)")
        let fresh = try Notices.generate(packageRoot: SourceTree.packageRoot)
        for e in fresh.entries { XCTAssertTrue(e.allowed, "\(e.name): \(e.licence) is not on the allow list") }
        XCTAssertEqual(try Notices.assetsWithoutLicence(packageRoot: SourceTree.packageRoot), [],
                       "third-party assets without a licence file: add <asset>.LICENSE.txt next to them")
        let committedURL = SourceTree.appSources.appendingPathComponent("Resources/\(Notices.fileName)")
        let committed = try String(contentsOf: committedURL, encoding: .utf8)
        XCTAssertEqual(committed, Notices.encode(fresh), "notices are stale: run `swift run dikiz-host-tool notices` in Packages/DikizKit")
    }

    // MARK: code ported from Zembil

    /// NOTICE lists exactly the files that carry the "Ported from Zembil" header, each with the Zembil source its
    /// header names; every such file says under which licence it stays and that it was changed for Dikiz.
    func testNoticeListsEveryPortedFile() throws {
        let notice = try String(contentsOf: SourceTree.repoRoot.appendingPathComponent("NOTICE"), encoding: .utf8)
        var listed: [String: String] = [:]
        var last: String?
        for line in notice.split(separator: "\n").map(String.init) {
            if line.hasPrefix("  Packages/") {
                last = line.trimmingCharacters(in: .whitespaces)
            } else if let path = last, line.trimmingCharacters(in: .whitespaces).hasPrefix("<- ") {
                listed[path] = line.trimmingCharacters(in: .whitespaces).dropFirst(3).split(separator: " ").first.map(String.init)
                last = nil
            }
        }
        XCTAssertGreaterThanOrEqual(listed.count, 31)
        let headed = try Self.portedFiles()
        XCTAssertEqual(Set(headed.keys), Set(listed.keys), "NOTICE and the headers disagree on which files are ported")
        for (path, source) in headed {
            XCTAssertEqual(listed[path], source, "\(path): NOTICE names another Zembil source than the header")
        }
        let licence = try String(contentsOf: SourceTree.repoRoot.appendingPathComponent("LICENSES/Apache-2.0.txt"), encoding: .utf8)
        XCTAssertEqual(Notices.identify(licence), ["Apache-2.0"])
    }

    /// The files with the "Ported from Zembil" header (from the repository root), each with the Zembil source its header
    /// names first; the header is checked on the way (licence, "Changed for Dikiz").
    static func portedFiles() throws -> [String: String] {
        var headed: [String: String] = [:]
        let roots = ["Packages/DikizKit/Sources", "Packages/DikizKit/Tests", "App"]
        for root in roots {
            let base = SourceTree.repoRoot.appendingPathComponent(root)
            for case let url as URL in FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) ?? .init() where url.pathExtension == "swift" {
                let text = try String(contentsOf: url, encoding: .utf8)
                guard text.hasPrefix("// Ported from Zembil") else {
                    XCTAssertFalse(text.prefix(2000).contains("Ported from Zembil"), "\(url.path): the header is the file's first line")
                    continue
                }
                let header = text.split(separator: "\n").prefix(8).joined(separator: "\n")
                XCTAssertTrue(header.hasPrefix("// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),\n// preview/"), url.path)
                XCTAssertTrue(header.contains("Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE."), url.path)
                XCTAssertTrue(header.contains("// Changed for Dikiz:"), url.path)
                // "// preview/…/Look.swift. Copyright …" or "// preview/…/WideSections.swift (StackedSliderRow). …"
                let source = header.split(separator: "\n")[1].dropFirst(3).split(separator: " ").first.map { String($0.hasSuffix(".") ? $0.dropLast() : $0) }
                let relative = String(url.standardizedFileURL.path.dropFirst(SourceTree.repoRoot.standardizedFileURL.path.count + 1))
                headed[relative] = source
            }
        }
        return headed
    }

    /// The ported code is in the app's notices (About): Zembil, under Apache-2.0, with its licence text; a ported entry
    /// whose folder is gone fails the generator.
    func testPortedCodeIsInTheNotices() throws {
        let dir = SourceTree.packageRoot.appendingPathComponent(Notices.componentsPath)
        let parts = try Notices.loadComponents(in: dir)
        XCTAssertEqual(parts.ported.map(\.name), ["Zembil"])
        let zembil = try XCTUnwrap(parts.ported.first)
        XCTAssertEqual(zembil.version, "1.0.0")
        for path in zembil.paths {
            XCTAssertTrue(FileManager.default.fileExists(atPath: SourceTree.packageRoot.appendingPathComponent(path).path), path)
        }
        // Every file with the port's header is under one of the paths (the window, its kit, the glass rim, the picture
        // tool, the tests), and every path holds one.
        let headed = try Self.portedFiles().keys.map { String($0.dropFirst("Packages/DikizKit/".count)) }
        XCTAssertFalse(headed.isEmpty)
        for file in headed {
            XCTAssertTrue(zembil.paths.contains { file == $0 || file.hasPrefix($0 + "/") }, "\(file) is not under components.json's paths")
        }
        for path in zembil.paths {
            XCTAssertTrue(headed.contains { $0 == path || $0.hasPrefix(path + "/") }, "\(path) holds no ported file")
        }
        // Zembil's NOTICE travels with its licence text (Apache 2.0 §4 d), and the text says what was ported.
        let text = try String(contentsOf: dir.appendingPathComponent(zembil.text), encoding: .utf8)
        XCTAssertEqual(Notices.identify(text), ["Apache-2.0"])
        XCTAssertTrue(text.contains("This product is licensed under the Apache License, Version 2.0 (see LICENSE)."))
        XCTAssertTrue(text.contains("glass\nrim and lens of the preview extensions' floating controls"))
        XCTAssertFalse(text.contains("see NOTICE"), "NOTICE is not in the app; its words are")
        let committed = try Data(contentsOf: SourceTree.appSources.appendingPathComponent("Resources/\(Notices.fileName)"))
        let file = try JSONDecoder().decode(NoticesFile.self, from: committed)
        let entry = try XCTUnwrap(file.entries.first { $0.name == "Zembil" })
        XCTAssertEqual(entry.licence, "Apache-2.0")
        XCTAssertTrue(entry.allowed)
        XCTAssertTrue(entry.text.contains("Apache License"))
    }
}

final class L10nTests: XCTestCase {
    static func strings(_ lang: String) throws -> [String: String] {
        let url = SourceTree.appSources.appendingPathComponent("\(lang).lproj/Localizable.strings")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    }

    func testEnglishFileIsGeneratedFromCode() throws {
        let url = SourceTree.appSources.appendingPathComponent("en.lproj/Localizable.strings")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), L10n.englishStringsFile(),
                       "stale: run `swift run dikiz-host-tool strings`")
        let en = try Self.strings("en")
        for s in Str.allCases { XCTAssertEqual(en[s.key], s.rawValue, s.key) }
    }

    func testTurkishIsCompleteAndKeepsPlaceholders() throws {
        let tr = try Self.strings("tr")
        let keys = Set(Str.allCases.map(\.key))
        XCTAssertEqual(Set(tr.keys).subtracting(keys), [], "unknown keys in tr.lproj")
        XCTAssertEqual(keys.subtracting(tr.keys).sorted(), [], "missing Turkish strings")
        for s in Str.allCases {
            let t = try XCTUnwrap(tr[s.key])
            XCTAssertFalse(t.trimmingCharacters(in: .whitespaces).isEmpty, s.key)
            XCTAssertEqual(L10n.placeholders(in: t), L10n.placeholders(in: s.rawValue), "placeholders differ for \(s.key)")
            XCTAssertEqual(String(format: t, arguments: ["1", "2"].map { $0 as NSString }).contains("%"), false, s.key)
        }
    }

    func testFormatting() {
        XCTAssertEqual(L10n.format(.summaryReach, 3, 4), "3 of 4 claimed previews and thumbnails reach Dikiz")
        XCTAssertEqual(L10n.format(.versionLine, "0.1.0", "1"), "Version 0.1.0 (1)")
        XCTAssertEqual(L10n.text(.sectionGeneral), "General")
        XCTAssertEqual(L10n.placeholders(in: "%2$@ x %1$@ %@"), ["%1$@", "%2$@", "%@"])
    }

    func testTurkishLookupThroughABundle() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("l10n-\(UUID().uuidString).bundle")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("tr.lproj"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: SourceTree.appSources.appendingPathComponent("tr.lproj/Localizable.strings"),
                                         to: dir.appendingPathComponent("tr.lproj/Localizable.strings"))
        let bundle = try XCTUnwrap(Bundle(url: dir))
        let path = try XCTUnwrap(bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "tr"))
        let tr = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
        XCTAssertEqual(tr[Str.sectionTryFile.key], "Dosya Dene")
    }

    /// Views must not use raw English literals: every visible string goes through L10n (Chrome/ included).
    func testNoUnlocalisedLiteralsInViews() throws {
        let walker = try XCTUnwrap(FileManager.default.enumerator(atPath: SourceTree.hostSources.path))
        let files = walker.allObjects.compactMap { $0 as? String }.filter { $0.hasSuffix(".swift") }
        XCTAssertTrue(files.contains("Chrome/Kit/GlassButton.swift") && files.contains("Chrome/Window/SettingsWindowRoot.swift"), "Chrome/ is scanned too")
        let pattern = try NSRegularExpression(pattern: #"\b(Text|Button|Toggle|Label|Section|TableColumn|Picker|ProgressView|LabeledContent)\("[A-Za-z]"#)
        var offenders: [String] = []
        for f in files {
            let text = try String(contentsOf: SourceTree.hostSources.appendingPathComponent(f), encoding: .utf8)
            for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let s = String(line)
                if pattern.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil { offenders.append("\(f):\(i + 1)") }
            }
        }
        XCTAssertEqual(offenders, [])
    }
}
