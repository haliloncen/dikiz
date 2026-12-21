import UniformTypeIdentifiers
import XCTest
@testable import CatalogTool
import TypeCatalog

final class CatalogToolTests: XCTestCase {
    /// Repository root, from this file's location.
    static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    func load() throws -> [CatalogFile] {
        try CatalogLoader.load(catalogDir: Self.repo.appendingPathComponent("Catalog"))
    }

    func testCatalogIsValid() throws {
        let problems = CatalogValidator.validate(try load())
        XCTAssertEqual(problems, [], problems.map(\.description).joined(separator: "\n"))
    }

    func testGeneratedSwiftTablesAreUpToDate() throws {
        XCTAssertNoThrow(try CatalogGenerator.run(repo: Self.repo, check: true))
    }

    /// The catalog must claim whatever THIS Mac resolves each extension to.
    ///
    /// This Mac: it reads this Mac's type database (LaunchServices: macOS's declarations and every installed app's) by
    /// design, to find the types the catalog should add; the answer depends on the macOS version and the apps here. CI
    /// skips it (`SWIFT_TEST_SKIP` matches `ThisMac`, .github/workflows/ci.yml); run it on the Mac the catalog is made on.
    func testCatalogMatchesThisMac() throws {
        var mismatches: [String] = []
        for file in try load() {
            for t in file.types where t.preview != nil || t.thumbnail != nil {
                for ext in t.extensionList {
                    guard let id = UTType(filenameExtension: ext)?.identifier else { continue }
                    if !t.claimed.contains(id) {
                        // An id in Dikiz's own namespace comes from a Dikiz build registered here, not from macOS or
                        // another app: that copy is stale, unregister it rather than add the id.
                        let hint = id.hasPrefix("works.halil.") ? "; a Dikiz build registered on this Mac declares it: unregister that copy (scripts/unregister.sh <app>)"
                            : "; add it to utis"
                        mismatches.append("\(file.family)/\(t.id): .\(ext) resolves to \(id) on this Mac\(hint)")
                    }
                }
            }
        }
        XCTAssertEqual(mismatches, [], mismatches.joined(separator: "\n"))
    }

    func testValidatorCatchesBadDynAndDuplicates() throws {
        let bad = try CatalogLoader.loadFile(fixture("bad.yaml"))
        let problems = CatalogValidator.validate([bad])
        XCTAssertTrue(problems.contains { $0.message.contains("dyn missing") })
        XCTAssertTrue(problems.contains { $0.message.contains("already in") })
        XCTAssertTrue(problems.contains { $0.message.contains("unknown preview appex") })
    }

    func testClaimsRespectThumbnailExclude() throws {
        let claims = CatalogGenerator.claims(try load())
        XCTAssertTrue(claims["CodePreview"]?.contains("public.mpeg-2-transport-stream") == true)
        XCTAssertFalse(claims["TextThumbnail"]?.contains("public.mpeg-2-transport-stream") == true)
        XCTAssertTrue(claims["PlainPreview"]?.contains("public.data") == true)
    }

    /// The generated tables carry the thumbnail rule gen-catalog applies (`ThumbnailAgentRules.thumbnailClaims`),
    /// so the app's catalog fallback (ClaimTable) lists the same thumbnail ids as the appex Info.plists, and the
    /// validator's forbidden list is the one the app's Quick Look prediction uses.
    func testGeneratedEntriesCarryTheThumbnailRule() throws {
        XCTAssertEqual(CatalogValidator.forbiddenThumbnailExtensions, ThumbnailAgentRules.forbiddenExtensions)
        let files = try load()
        let byID = Dictionary(Catalog.all.map { ($0.family + "/" + $0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var perAppex: [String: Set<String>] = [:]
        for file in files {
            for t in file.types {
                let e = try XCTUnwrap(byID[file.family + "/" + t.id], t.id)
                XCTAssertEqual(e.thumbnailExclude, t.thumbnail_exclude ?? [], t.id)
                if let th = t.thumbnail { perAppex[th, default: []].formUnion(e.thumbnailIdentifiers) }
            }
        }
        let claims = CatalogGenerator.claims(files)
        for appex in CatalogValidator.thumbnailAppexes {
            XCTAssertEqual(perAppex[appex] ?? [], Set(claims[appex] ?? []), appex)
        }
    }

    /// Each of these ended the thumbnail agent's reading of an appex's list on macOS 27.3: the types
    /// after it got no thumbnail, without an error (docs/architecture.md, "Who draws a type").
    func testThumbnailClaimsHaveNoEntryThatEndsTheList() throws {
        let claims = CatalogGenerator.claims(try load())
        for appex in CatalogValidator.thumbnailAppexes {
            let list = try XCTUnwrap(claims[appex])
            XCTAssertFalse(list.isEmpty, appex)
            XCTAssertEqual(list.filter { $0.hasPrefix("dyn.") || $0.hasSuffix(".sqlite") || $0.hasSuffix(".db") }, [], appex)
        }
        XCTAssertTrue(claims["DataPreview"]?.contains("works.halil.dikiz.sqlite") == true)
        XCTAssertTrue(claims["DataPreview"]?.contains { $0.hasPrefix("dyn.") } == true, "previews do reach dyn ids")
    }

    // MARK: Thumbnail claim rules (forbidden extensions, dyn ids)

    private func entry(_ id: String, extensions: [String] = [], utis: [String] = [], thumbnail: String? = "TextThumbnail",
                       exclude: [String]? = nil, imports: [ImportedType]? = nil) -> CatalogType {
        CatalogType(id: id, name: id, extensions: extensions, utis: utis,
                    dyn: extensions.map { DynUTI.identifier(forFilenameExtension: $0) },
                    preview: "CodePreview", thumbnail: thumbnail, thumbnail_exclude: exclude, imports: imports)
    }

    private func problems(_ types: [CatalogType]) -> [String] {
        CatalogValidator.validate([CatalogFile(family: "code", owner: "code", types: types)]).map(\.message)
    }

    func testValidatorRejectsThumbnailClaimsForForbiddenExtensions() {
        let pemImport = ImportedType(id: "works.halil.dikiz.pemx", description: "x", conforms_to: ["public.data"], extensions: ["pem", "txtx"])
        // An imported type that tags a forbidden extension.
        XCTAssertTrue(problems([entry("a", extensions: ["pem", "txtx"], imports: [pemImport])])
            .contains { $0.contains("works.halil.dikiz.pemx") && $0.contains("forbidden") })
        // ... is fine for the preview only.
        XCTAssertEqual(problems([entry("a", extensions: ["pem", "txtx"], exclude: ["works.halil.dikiz.pemx"], imports: [pemImport])]), [])
        XCTAssertEqual(problems([entry("a", extensions: ["pem", "txtx"], thumbnail: nil, imports: [pemImport])]), [])
        // A system type whose tags include a forbidden extension.
        XCTAssertTrue(problems([entry("b", utis: ["public.x509-certificate"])]).contains { $0.contains("public.x509-certificate") })
        XCTAssertEqual(problems([entry("b", utis: ["public.x509-certificate"], thumbnail: nil)]), [])
        // A listed id next to a forbidden extension may stand for it.
        XCTAssertTrue(problems([entry("c", extensions: ["db", "foo"], utis: ["org.example.foo"])]).contains { $0.contains("forbidden extension(s) db") })
        // Only the dyn id of a forbidden extension: never a thumbnail claim, so fine.
        XCTAssertEqual(problems([entry("d", extensions: ["keys"])]), [])
        for ext in ["pem", "key", "sqlite", "db", "asc", "dat", "keychain-db", "ovpn", "kdbx"] {
            XCTAssertTrue(CatalogValidator.forbiddenThumbnailExtensions.contains(ext), ext)
        }
        XCTAssertEqual(CatalogValidator.forbiddenThumbnailExtensions.count, 49)
    }

    func testValidatorRejectsDynIDsOutsideTheDynList() {
        let dynImport = ImportedType(id: "dyn.ah62d4rv4ge80n6xx", description: "x", conforms_to: ["public.data"], extensions: ["foo"])
        XCTAssertTrue(problems([entry("a", extensions: ["foo"], imports: [dynImport])]).contains { $0.contains("must not be a dyn id") })
        XCTAssertTrue(problems([entry("b", utis: ["dyn.ah62d4rv4ge80n6xx"])]).contains { $0.contains("belongs in 'dyn'") })
    }

    /// Live check against this Mac's type database: no thumbnail claim is a type the agent refuses.
    ///
    /// This Mac: the tags of a claimed type come from whoever declares it here (macOS, an installed app, a registered
    /// Dikiz build), by design. CI skips it (`SWIFT_TEST_SKIP` matches `ThisMac`, .github/workflows/ci.yml); the
    /// catalog's own extensions are checked against the same list everywhere (`testGeneratedEntriesCarryTheThumbnailRule`,
    /// the validator).
    func testThumbnailClaimsCarryNoForbiddenExtensionOnThisMac() throws {
        let claims = CatalogGenerator.claims(try load())
        var bad: [String] = []
        for appex in CatalogValidator.thumbnailAppexes {
            for id in claims[appex] ?? [] {
                let tags = Set((UTType(id)?.tags[.filenameExtension] ?? []).map { $0.lowercased() })
                let hit = tags.intersection(CatalogValidator.forbiddenThumbnailExtensions)
                if !hit.isEmpty || CatalogValidator.forbiddenThumbnailTypes.contains(id) {
                    bad.append("\(appex): \(id) (\(hit.sorted().joined(separator: ",")))")
                }
            }
        }
        XCTAssertEqual(bad, [], bad.joined(separator: "\n"))
    }

    // MARK: Exact claims (Quick Look ignores third-party parent claims)

    /// Types macOS declares that Dikiz now claims exactly (missing-exact-utis, 2026-12-19), with the
    /// preview and thumbnail appex each must reach. Parent claims (public.source-code, public.script)
    /// are never used for third parties, so every one has to be listed.
    static let exactClaims: [(uti: String, preview: String, thumbnail: String?)] = [
        ("public.pascal-source", "CodePreview", "TextThumbnail"),
        ("public.csh-script", "CodePreview", "TextThumbnail"),
        ("public.tcsh-script", "CodePreview", "TextThumbnail"),
        ("public.ada-source", "CodePreview", "TextThumbnail"),
        ("public.fortran-source", "CodePreview", "TextThumbnail"),
        ("public.fortran-77-source", "CodePreview", "TextThumbnail"),
        ("public.fortran-95-source", "CodePreview", "TextThumbnail"),
        ("public.nasm-assembly-source", "CodePreview", "TextThumbnail"),
        ("public.lex-source", "CodePreview", "TextThumbnail"),
        ("public.yacc-source", "CodePreview", "TextThumbnail"),
        ("public.c-plus-plus-inline-header", "CodePreview", "TextThumbnail"),
        ("public.c-source.preprocessed", "CodePreview", "TextThumbnail"),
        ("public.c-plus-plus-source.preprocessed", "CodePreview", "TextThumbnail"),
        ("public.objective-c-source.preprocessed", "CodePreview", "TextThumbnail"),
        ("public.objective-c-plus-plus-source.preprocessed", "CodePreview", "TextThumbnail"),
        ("public.precompiled-c-header", "CodePreview", "TextThumbnail"),
        ("public.precompiled-c-plus-plus-header", "CodePreview", "TextThumbnail"),
        ("public.opencl-source", "CodePreview", "TextThumbnail"),
        ("public.mig-source", "CodePreview", "TextThumbnail"),
        ("public.module-map", "CodePreview", "TextThumbnail"),
        ("public.pkl-source", "CodePreview", "TextThumbnail"),
        ("public.dylan-source", "CodePreview", "TextThumbnail"),
        ("public.m3u-playlist", "CodePreview", "TextThumbnail"),
        ("com.apple.applescript.text", "CodePreview", "TextThumbnail"),
        ("com.apple.applescript.script", "CodePreview", "TextThumbnail"),
        ("com.apple.clips-source", "CodePreview", "TextThumbnail"),
        ("com.apple.iig-source", "CodePreview", "TextThumbnail"),
        ("com.apple.tightbeam-source", "CodePreview", "TextThumbnail"),
        ("com.apple.symbol-export", "CodePreview", "TextThumbnail"),
        ("com.apple.xcode.configsettings", "CodePreview", "TextThumbnail"),
        ("com.apple.xcode.xcfilelist", "CodePreview", "TextThumbnail"),
        ("com.apple.dt.storekit", "CodePreview", "TextThumbnail"),
        ("com.apple.crashreport", "CodePreview", "TextThumbnail"),
        ("com.apple.hangreport", "CodePreview", "TextThumbnail"),
        ("com.apple.spinreport", "CodePreview", "TextThumbnail"),
        ("com.apple.panicreport", "CodePreview", "TextThumbnail"),
        ("com.apple.gpurestart", "CodePreview", "TextThumbnail"),
        ("com.apple.shutdownstall", "CodePreview", "TextThumbnail"),
        ("com.apple.ips", "CodePreview", "TextThumbnail"),
        ("com.apple.crashlog.synced", "CodePreview", "TextThumbnail"),
        ("com.apple.chess.pgn", "CodePreview", "TextThumbnail"),
        ("com.apple.chess.game", "CodePreview", "TextThumbnail"),
        ("com.epicgames.uproject", "CodePreview", "TextThumbnail"),
        ("org.jsoncanvas.canvas", "CodePreview", "TextThumbnail"),
        ("org.khronos.glsl.geometry-shader", "CodePreview", "TextThumbnail"),
        ("org.khronos.glsl.tess-control-shader", "CodePreview", "TextThumbnail"),
        ("org.khronos.glsl.tess-evaluation-shader", "CodePreview", "TextThumbnail"),
        ("com.apple.documentation.tutorial", "MarkdownPreview", "TextThumbnail"),
        ("com.apple.documentation.guide", "MarkdownPreview", "TextThumbnail"),
        ("com.apple.mxi.file", "PlainPreview", "PlainThumbnail"),
        ("com.apple.traditional-mac-plain-text", "PlainPreview", "PlainThumbnail"),
        ("public.utf8-plain-text", "PlainPreview", "PlainThumbnail"),
        ("public.utf8-tab-separated-values-text", "DataPreview", "TextThumbnail"),
        ("com.apple.dt.document.ascii-property-list", "DataPreview", "TextThumbnail"),
        ("com.apple.property-list", "DataPreview", "TextThumbnail"),
        ("com.apple.xml-property-list", "DataPreview", "TextThumbnail"),
        ("com.apple.binary-property-list", "DataPreview", "TextThumbnail"),
        ("com.apple.xcode.entitlements-property-list", "DataPreview", "TextThumbnail"),
        ("com.apple.xcode.app-privacy-property-list", "DataPreview", "TextThumbnail"),
        ("org.matroska.mka", "MediaPreview", "MediaThumbnail"),
    ]

    func testSystemTypesAreClaimedExactly() throws {
        let claims = CatalogGenerator.claims(try load())
        for c in Self.exactClaims {
            XCTAssertTrue(claims[c.preview]?.contains(c.uti) == true, "\(c.uti) not in \(c.preview)")
            if let th = c.thumbnail {
                XCTAssertTrue(claims[th]?.contains(c.uti) == true, "\(c.uti) not in \(th)")
            }
            XCTAssertEqual(Catalog.entry(forUTI: c.uti)?.preview, c.preview, c.uti)
        }
        // Never claimed. USDA: Apple's 3D extension (SceneKit/Hydra) declares the same exact UTI and
        // Apple wins exact-UTI ties, and taking it would trade a 3D view for text even where we
        // won. com.apple.structured-text has no filename-extension tag, so no file reaches it by name.
        // (Neither is in +[QLUTIManager internallyClaimedTypes].)
        let all = Set(claims.values.flatMap { $0 })
        XCTAssertFalse(all.contains("com.pixar.universal-scene-description-utf8"))
        XCTAssertFalse(all.contains("com.apple.structured-text"))
        // WebM and .mka: cover art, else a facts card (Apple draws no WebM thumbnail, m2 2026-12-19).
        XCTAssertTrue(claims["MediaThumbnail"]?.contains("org.webmproject.webm") == true)
        XCTAssertTrue(claims["MediaThumbnail"]?.contains("org.matroska.mka") == true)
    }

    /// go.mod, go.sum, go.work and .env.<x> resolve to dyn ids: previews only, one owner per suffix.
    func testDynSuffixClaimsArePreviewOnly() throws {
        let claims = CatalogGenerator.claims(try load())
        let dyn = ["mod", "sum", "work", "test", "dev", "prod", "ci", "keys"].map { DynUTI.identifier(forFilenameExtension: $0) }
        XCTAssertEqual(dyn[0], "dyn.ah62d4rv4ge80455e")
        XCTAssertEqual(dyn[3], "dyn.ah62d4rv4ge81k3pxsu")
        for id in dyn {
            XCTAssertTrue(claims["CodePreview"]?.contains(id) == true, id)
            for appex in CatalogValidator.thumbnailAppexes { XCTAssertFalse(claims[appex]?.contains(id) == true, "\(appex) \(id)") }
        }
        XCTAssertEqual(Catalog.entry(forExtension: "mod")?.id, "go-module-files")
        XCTAssertEqual(Catalog.entry(forExtension: "test")?.id, "env")
        XCTAssertEqual(Catalog.entry(for: URL(fileURLWithPath: "/tmp/go.mod"))?.id, "build-files")
        XCTAssertEqual(Catalog.entry(for: URL(fileURLWithPath: "/tmp/.env.test"))?.id, "env")
        XCTAssertEqual(Catalog.entry(forExtension: "xm")?.id, "tracker")
    }

    /// Extensions whose dyn ids were unclaimed although their language is mapped: `.dylan` (macOS
    /// tags public.dylan-source with the misspelled `.dlyan`), glslang's `.tesc`/`.tese`, Unreal's
    /// `.uplugin`. Each is imported, so previews and thumbnails both reach Dikiz.
    func testMappedExtensionsAreClaimed() throws {
        let claims = CatalogGenerator.claims(try load())
        let cases: [(ext: String, entry: String, imported: String)] = [
            ("dylan", "code-system-languages", "works.halil.dikiz.dylan"),
            ("tesc", "shaders", "works.halil.dikiz.glsl-tessellation"),
            ("tese", "shaders", "works.halil.dikiz.glsl-tessellation"),
            ("uplugin", "json", "works.halil.dikiz.uplugin"),
        ]
        for c in cases {
            XCTAssertEqual(Catalog.entry(forExtension: c.ext)?.id, c.entry, c.ext)
            XCTAssertTrue(claims["CodePreview"]?.contains(DynUTI.identifier(forFilenameExtension: c.ext)) == true, c.ext)
            XCTAssertTrue(claims["CodePreview"]?.contains(c.imported) == true, c.ext)
            XCTAssertTrue(claims["TextThumbnail"]?.contains(c.imported) == true, c.ext)
        }
        XCTAssertEqual(DynUTI.identifier(forFilenameExtension: "dylan"), "dyn.ah62d4rv4ge80k8pqqf1a", "measured with UTType on macOS 27.3")
    }

    /// The validator asks this Mac's type database for a system type's tags, so a type with a
    /// forbidden extension is caught even when the static list does not name it.
    func testValidatorReadsSystemTypeTags() {
        XCTAssertTrue(CatalogValidator.forbiddenTags(ofSystemType: "public.x509-certificate").contains("pem"))
        XCTAssertTrue(CatalogValidator.forbiddenTags(ofSystemType: "com.apple.keychain").contains("keychain-db"))
        XCTAssertEqual(CatalogValidator.forbiddenTags(ofSystemType: "public.json"), [])
        XCTAssertEqual(CatalogValidator.forbiddenTags(ofSystemType: "dyn.ah62d4rv4ge80n6xx"), [])
        XCTAssertEqual(CatalogValidator.forbiddenTags(ofSystemType: "org.example.unknown-type"), [])
        // On this Mac the static fallback list is fully covered by the live lookup.
        for id in CatalogValidator.forbiddenThumbnailTypes {
            XCTAssertFalse(CatalogValidator.forbiddenTags(ofSystemType: id).isEmpty, id)
        }
        // A system type with a forbidden tag is a thumbnail problem until it is excluded.
        var t = CatalogType(id: "e", name: "e", extensions: [], utis: ["public.x509-certificate"], dyn: [],
                            preview: "CodePreview", thumbnail: "TextThumbnail", thumbnail_exclude: nil, imports: nil)
        XCTAssertTrue(CatalogValidator.thumbnailProblems(t).contains { $0.contains("public.x509-certificate") })
        t.thumbnail_exclude = ["public.x509-certificate"]
        XCTAssertEqual(CatalogValidator.thumbnailProblems(t), [])
    }

    // MARK: Declarations (every claim declared by macOS or by Dikiz)

    /// Every id the catalog claims is declared by macOS (Catalog/system-types.yaml) or imported by Dikiz,
    /// never only by another app: `org.jsoncanvas.canvas` and `org.matroska.mka` lost their only
    /// declaration on 2026-12-19 when another app's went away, and `.canvas`/`.mka` lost their thumbnails.
    /// gen-catalog fails the same way, so a claim without a declaration breaks the build.
    func testEveryClaimIsDeclaredByMacOSOrDikiz() throws {
        let files = try load()
        let record = try SystemTypes.loadRecord(repo: Self.repo)
        let system = record.types
        let problems = CatalogValidator.declarationProblems(files, systemTypes: Set(system.keys), systemExtensions: record.extensionOwners)
        XCTAssertEqual(problems, [], problems.map(\.description).joined(separator: "\n"))
        // Markdown flavours other apps declare are imported without tags: macOS gives md and markdown to
        // net.daringfireball.markdown, and a second claim on them would only conflict.
        for id in ["public.markdown", "io.typora.markdown", "net.ia.markdown"] {
            let imp = try XCTUnwrap(CatalogGenerator.importedTypes(files).first { $0.id == id }, id)
            XCTAssertEqual(imp.extensions, [], id)
            XCTAssertEqual(imp.conforms_to, ["net.daringfireball.markdown"], id)
        }
        // The two ids that lost their declaration, now Dikiz's own.
        let imports = Dictionary(CatalogGenerator.importedTypes(files).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let canvas = try XCTUnwrap(imports["org.jsoncanvas.canvas"])
        XCTAssertEqual(canvas.conforms_to, ["public.json"])
        XCTAssertEqual(canvas.extensions, ["canvas"])
        let mka = try XCTUnwrap(imports["org.matroska.mka"])
        XCTAssertEqual(mka.conforms_to, ["public.audio"])
        XCTAssertEqual(mka.extensions, ["mka"])
        XCTAssertTrue(mka.mime_types?.contains("audio/x-matroska") == true)
        let claims = CatalogGenerator.claims(files)
        XCTAssertTrue(claims["TextThumbnail"]?.contains("org.jsoncanvas.canvas") == true)
        XCTAssertTrue(claims["MediaThumbnail"]?.contains("org.matroska.mka") == true)
        // Xcode is another app: its types are imported too (its own export wins where Xcode is installed).
        for id in ["com.apple.xcode.configsettings", "com.apple.xcode.entitlements-property-list", "public.module-map"] {
            XCTAssertNotNil(imports[id], id)
        }
        // macOS's own types are never imported.
        for id in ["public.json", "com.apple.property-list", "net.daringfireball.markdown", "org.webmproject.webm"] {
            XCTAssertNotNil(system[id], id)
            XCTAssertNil(imports[id], id)
        }
    }

    /// Catalog/system-types.yaml is what the system bundles of the macOS it names declare (scripts/gen-catalog
    /// rewrites it; after a macOS update a removed id is a type macOS stopped declaring: import it). Compared
    /// only on that macOS: another one (an update, another Mac) declares other types, and that is a note to
    /// regenerate, not a broken catalog (gen-catalog --check warns the same way).
    func testSystemTypeListMatchesThisMac() throws {
        let files = try load()
        let record = try SystemTypes.loadRecord(repo: Self.repo)
        let declarations = SystemTypes.scanDeclarations()
        let scan = SystemTypes.record(for: files, system: declarations)
        // The scan sees CoreTypes' extension tags too.
        XCTAssertTrue(declarations.extensions["md"]?.contains("net.daringfireball.markdown") == true)
        try XCTSkipUnless(record.macos == scan.macos, "recorded on macOS \(record.macos ?? "?"), this Mac runs \(scan.macos ?? "?"): "
                          + SystemTypes.differences(recorded: record, scanned: scan).joined(separator: "; ") + " (run scripts/gen-catalog)")
        let recorded = Set(record.types.keys), scanned = Set(scan.types.keys)
        XCTAssertEqual(recorded.subtracting(scanned).sorted(), [], "listed, but this Mac's system bundles do not declare them")
        XCTAssertEqual(scanned.subtracting(recorded).sorted(), [], "declared by macOS, not listed; run scripts/gen-catalog")
        XCTAssertEqual(record.extensions, scan.extensions, "extension owners; run scripts/gen-catalog")
        XCTAssertEqual(SystemTypes.yaml(scan), try String(contentsOf: Self.repo.appendingPathComponent(SystemTypes.fileName), encoding: .utf8))
        // The scan sees CoreTypes and the system apps (Console declares com.apple.ips, macOS 27.3).
        let system = SystemTypes.scan()
        XCTAssertEqual(system["public.json"], "CoreServices/CoreTypes.bundle")
        XCTAssertNotNil(system["com.apple.ips"])
        XCTAssertNil(system["org.jsoncanvas.canvas"])
        XCTAssertNil(system["com.apple.xcode.configsettings"], "Xcode is not part of macOS")
    }

    func testDeclarationCheckCatchesUndeclaredClaimsAndSystemImports() {
        let system: Set<String> = ["public.json", "public.data", "public.source-code"]
        func check(_ t: CatalogType) -> [String] {
            CatalogValidator.declarationProblems([CatalogFile(family: "code", owner: "code", types: [t])], systemTypes: system).map(\.message)
        }
        // A claim only another app declares.
        XCTAssertTrue(check(entry("a", extensions: ["foo"], utis: ["org.example.foo"])).contains { $0.contains("claims org.example.foo") })
        // Imported: fine; dyn ids and system ids never need an import.
        let foo = ImportedType(id: "org.example.foo", description: "x", conforms_to: ["public.json"], extensions: ["foo"])
        XCTAssertEqual(check(entry("a", extensions: ["foo"], utis: ["org.example.foo", "public.json"], imports: [foo])), [])
        XCTAssertEqual(check(entry("a", extensions: ["foo"], utis: ["ORG.EXAMPLE.FOO"], imports: [foo])), [], "ids compare without case")
        // An entry without appexes claims nothing.
        var idle = entry("b", extensions: ["foo"], utis: ["org.example.bar"], thumbnail: nil)
        idle.preview = nil
        XCTAssertEqual(check(idle), [])
        // Importing a system type is allowed: on an older macOS the system may not declare it (the app runs
        // from 15, the list is this Mac's); where it does, the system's declaration wins.
        let json = ImportedType(id: "public.json", description: "x", conforms_to: ["public.data"], extensions: ["foo"])
        XCTAssertEqual(check(entry("c", extensions: ["foo"], imports: [json])), [])
        // An import that carries an extension a system type carries: the system type keeps it, so the tag only
        // adds a conflict. Its own id may carry it (importing a system type with its own tags), others may not.
        let owners: [String: Set<String>] = ["md": ["net.daringfireball.markdown"], "foo": ["public.json"]]
        func checkTags(_ t: CatalogType) -> [String] {
            CatalogValidator.declarationProblems([CatalogFile(family: "markdown", owner: "markdown", types: [t])],
                                                 systemTypes: system.union(["net.daringfireball.markdown"]), systemExtensions: owners).map(\.message)
        }
        let typora = ImportedType(id: "io.typora.markdown", description: "x", conforms_to: ["net.daringfireball.markdown"], extensions: ["MD", "markdown"])
        XCTAssertEqual(checkTags(entry("m", extensions: ["md"], imports: [typora])),
                       ["import io.typora.markdown carries .MD, which macOS gives to net.daringfireball.markdown (Catalog/system-types.yaml); import it with extensions: []"])
        var untagged = typora
        untagged.extensions = []
        XCTAssertEqual(checkTags(entry("m", extensions: ["md"], imports: [untagged])), [])
        XCTAssertEqual(checkTags(entry("c", extensions: ["foo"], imports: [json])), [], "a system type's own tags")
        // Conforming to an id nobody declares.
        let orphan = ImportedType(id: "org.example.foo", description: "x", conforms_to: ["org.example.parent"], extensions: ["foo"])
        XCTAssertTrue(check(entry("d", extensions: ["foo"], imports: [orphan])).contains { $0.contains("conforms to org.example.parent") })
    }

    /// Imports may carry MIME types and may have no extension (name-based types, untagged Xcode types).
    func testImportedDeclarationsCarryMIMETypesAndOptionalExtensions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("catalog-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let template = dir.appendingPathComponent("Info.plist")
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "x"], format: .xml, options: 0).write(to: template)
        let data = try CatalogGenerator.appInfoPlist(template: template, imports: [
            ImportedType(id: "org.matroska.mka", description: "Matroska audio", conforms_to: ["public.audio"], extensions: ["MKA"],
                         mime_types: ["audio/x-matroska"]),
            ImportedType(id: "com.docker.dockerfile", description: "Dockerfile", conforms_to: ["public.source-code"], extensions: []),
        ])
        let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let decls = try XCTUnwrap(plist["UTImportedTypeDeclarations"] as? [[String: Any]])
        let tags = try XCTUnwrap(decls[0]["UTTypeTagSpecification"] as? [String: [String]])
        XCTAssertEqual(tags["public.filename-extension"], ["mka"])
        XCTAssertEqual(tags["public.mime-type"], ["audio/x-matroska"])
        XCTAssertNil(decls[1]["UTTypeTagSpecification"])
        XCTAssertEqual(decls[1]["UTTypeConformsTo"] as? [String], ["public.source-code"])
    }
}
