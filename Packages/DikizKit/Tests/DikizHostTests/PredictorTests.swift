import Core
import TypeCatalog
import UniformTypeIdentifiers
import XCTest
@testable import DikizHost

/// Precedence scenarios taken from the measurements on macOS 27.3 (the spike of 2026-12-19 and the
/// 2026-12-19 takeover experiments; `AppleQuickLookLists`), with a synthetic type tree so the
/// expectations do not depend on this Mac's LaunchServices state.
final class PredictorTests: XCTestCase {
    /// child -> parents
    static let tree: [String: [String]] = [
        "public.item": [], "public.data": ["public.item"], "public.content": [],
        "public.text": ["public.data", "public.content"],
        "public.plain-text": ["public.text"],
        "public.source-code": ["public.plain-text"],
        "public.swift-source": ["public.source-code"],
        "net.daringfireball.markdown": ["public.plain-text"],
        "public.json": ["public.text"],
        "public.yaml": ["public.text"],
        "org.golang.golang": ["public.source-code"],
        "public.standard-tesselated-geometry-format": ["public.data"],
        "public.comma-separated-values-text": ["public.text"], "public.svg-image": ["public.data"],
        "org.oasis-open.opendocument.text": ["public.data", "public.content"],
        "org.xiph.ogg-audio": ["public.data", "public.content"],
        "public.pascal-source": ["public.source-code"],
        "public.x509-certificate": ["public.data"],
        "com.adobe.pdf": ["public.data", "public.content"], "public.png": ["public.data", "public.content"],
        "org.openxmlformats.wordprocessingml.document": ["public.data", "public.content"],
        "public.mpeg-4": ["public.data", "public.content"], "public.zip-archive": ["public.data"],
    ]

    static let oracle = TypeOracle(
        resolveExtension: { ext in
            ["md": "net.daringfireball.markdown", "txt": "public.plain-text", "swift": "public.swift-source",
             "yaml": "public.yaml", "json": "public.json", "stl": "public.standard-tesselated-geometry-format",
             "pdf": "com.adobe.pdf", "png": "public.png", "docx": "org.openxmlformats.wordprocessingml.document",
             "mp4": "public.mpeg-4", "zip": "public.zip-archive", "csv": "public.comma-separated-values-text",
             "svg": "public.svg-image", "odt": "org.oasis-open.opendocument.text", "ogg": "org.xiph.ogg-audio",
             "pas": "public.pascal-source", "pem": "public.x509-certificate"][ext]
                ?? DynUTI.identifier(forFilenameExtension: ext)
        },
        conforms: { a, b in conforms(a, b) },
        isDeclared: { tree[$0] != nil })

    static func conforms(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        if a.hasPrefix("dyn.") { return b == "public.data" || b == "public.item" }
        return (tree[a] ?? []).contains { conforms($0, b) }
    }

    static func ext(_ id: String, _ point: InstalledExtension.Point, _ types: [String], owner: InstalledExtension.Owner? = nil,
                    election: InstalledExtension.Election = .automatic, path: String? = nil, name: String? = nil) -> InstalledExtension {
        InstalledExtension(bundleID: id, path: path ?? "/x/\(id).appex", point: point, owner: owner, election: election,
                           displayName: name ?? id, supportedTypes: types)
    }

    static let apple: [InstalledExtension] = [
        ext("com.apple.QLPreviewGenerationExtension", .preview,
            ["public.plain-text", "public.json", "com.apple.property-list", "public.xml", "net.daringfireball.markdown"]),
        ext("com.apple.quicklook.thumbnail.TextExtension", .thumbnail, ["public.plain-text", "public.json", "public.xml"]),
        ext("com.apple.quicklook.thumbnail.MarkdownExtension", .thumbnail, ["net.daringfireball.markdown"]),
        ext("com.apple.HydraQLThumbnailExtension", .thumbnail, ["public.standard-tesselated-geometry-format"]),
        ext("com.apple.HydraQLPreviewExtension", .preview, ["public.standard-tesselated-geometry-format"]),
    ]

    static let dikiz: [InstalledExtension] = [
        ext("works.halil.dikiz.code.preview", .preview,
            ["public.swift-source", "public.json", "public.yaml", "org.golang.golang", DynUTI.identifier(forFilenameExtension: "go")]),
        ext("works.halil.dikiz.markdown.preview", .preview, ["net.daringfireball.markdown"]),
        ext("works.halil.dikiz.plain.preview", .preview, ["public.plain-text", "public.data"]),
        ext("works.halil.dikiz.diagram.preview", .preview, [DynUTI.identifier(forFilenameExtension: "gv")]),
        ext("works.halil.dikiz.text.thumbnail", .thumbnail,
            ["public.swift-source", "public.yaml", "net.daringfireball.markdown", "org.golang.golang", DynUTI.identifier(forFilenameExtension: "go")]),
        ext("works.halil.dikiz.plain.thumbnail", .thumbnail, ["public.plain-text", "public.data"]),
        ext("works.halil.dikiz.print3d.thumbnail", .thumbnail, ["public.standard-tesselated-geometry-format"]),
        ext("works.halil.dikiz.print3d.preview", .preview, ["public.standard-tesselated-geometry-format"]),
        ext("works.halil.dikiz.data.preview", .preview, ["public.comma-separated-values-text"]),
        ext("works.halil.dikiz.media.preview", .preview, ["org.xiph.ogg-audio"]),
    ]

    static let goImport = ImportedType(identifier: "org.golang.golang", extensions: ["go"], conformsTo: ["public.source-code"])

    func facts(_ q: String, imports: [ImportedType] = []) -> TypeFacts {
        TypeFacts.resolve(q, oracle: Self.oracle, imports: imports)
    }

    func predict(_ q: String, extra: [InstalledExtension] = [], imports: [ImportedType] = [])
        -> (QuickLookPredictor.Prediction, QuickLookPredictor.Prediction) {
        let exts = Self.apple + Self.dikiz + extra
        let o = Self.oracle.including(imports)
        let f = TypeFacts.resolve(q, oracle: o, imports: imports)
        return (QuickLookPredictor.preview(for: f, extensions: exts, oracle: o),
                QuickLookPredictor.thumbnail(for: f, extensions: exts, oracle: o))
    }

    /// Markdown is on Apple's "external generators preferred" list: our exact claim beats Apple's exact claim,
    /// for the thumbnail too once the agent is fresh (measured after the agent restart).
    func testMarkdownPreviewAndThumbnailAreOurs() {
        let (p, t) = predict("md")
        XCTAssertEqual(p.winner?.ext.bundleID, "works.halil.dikiz.markdown.preview")
        XCTAssertEqual(p.reason, .externalPreferred)
        XCTAssertTrue(p.candidates.contains { $0.ext.owner == .apple }, "Apple's claim is listed")
        XCTAssertEqual(t.winner?.ext.bundleID, "works.halil.dikiz.text.thumbnail")
        XCTAssertEqual(t.reason, .externalPreferred)
    }

    /// JSON: preferred external, so our preview wins; our thumbnail extension does not claim it here, so
    /// Apple's exact claim draws the thumbnail.
    func testExternalPreferredNeedsOurExactClaim() {
        let (p, t) = predict("json")
        XCTAssertEqual(p.winner?.ext.bundleID, "works.halil.dikiz.code.preview")
        XCTAssertEqual(p.reason, .externalPreferred)
        XCTAssertEqual(t.winner?.ext.bundleID, "com.apple.quicklook.thumbnail.TextExtension")
        XCTAssertEqual(t.reason, .appleExactClaim)
    }

    /// public.plain-text is internally claimed: Quick Look asks no extension, our exact claims included.
    func testPlainTextIsApplesWhateverWeClaim() {
        let (p, t) = predict("txt")
        XCTAssertEqual(p.winner?.ext.owner, .apple)
        XCTAssertEqual(p.reason, .appleInternal)
        XCTAssertTrue(p.appleWins)
        XCTAssertTrue(p.candidates.contains { $0.ext.bundleID == "works.halil.dikiz.plain.preview" }, "our claim is listed")
        XCTAssertEqual(t.winner?.ext.owner, .apple)
        XCTAssertEqual(t.reason, .appleInternal)
        XCTAssertFalse(t.dikizWins, "PlainThumbnail claims public.plain-text exactly and still loses")
    }

    /// Measured with `.s`, `.ksh` and `.mk` (system types the agent had not seen): the exact claim wins.
    func testExactThumbnailClaimBeatsApplesSupertype() {
        let (p, t) = predict("swift")
        XCTAssertEqual(p.winner?.ext.bundleID, "works.halil.dikiz.code.preview")
        XCTAssertEqual(p.winner?.claim, "public.swift-source")
        XCTAssertEqual(t.winner?.ext.bundleID, "works.halil.dikiz.text.thumbnail")
        XCTAssertEqual(t.winner?.claim, "public.swift-source")
        XCTAssertEqual(t.reason, .mostSpecific)
        XCTAssertTrue(t.candidates.contains { $0.ext.owner == .apple })
    }

    func testYamlThumbnailIsOurs() {
        let (p, t) = predict("yaml")
        XCTAssertTrue(p.dikizWins)
        XCTAssertEqual(t.winner?.ext.bundleID, "works.halil.dikiz.text.thumbnail")
        XCTAssertEqual(t.reason, .mostSpecific)
    }

    func testImportedTypeThumbnailIsOurs() {
        let (p, t) = predict("go", imports: [Self.goImport])
        XCTAssertTrue(p.dikizWins)
        XCTAssertEqual(t.winner?.ext.bundleID, "works.halil.dikiz.text.thumbnail")
        XCTAssertEqual(t.reason, .mostSpecific)
        let f = facts("go", imports: [Self.goImport])
        XCTAssertTrue(f.assumedImport)
        XCTAssertEqual(f.identifier, "org.golang.golang")
        XCTAssertTrue(f.systemIdentifier.hasPrefix("dyn."))
    }

    func testUnimportedDynExtension() {
        // Without our import, .go is dyn.*: previews reach the dyn claim, thumbnails never do.
        let (p, t) = predict("go")
        XCTAssertEqual(p.winner?.ext.bundleID, "works.halil.dikiz.code.preview")
        XCTAssertNil(t.winner)
        XCTAssertEqual(t.reason, .dynamicNoThumbnail)
    }

    func testUnknownExtensionReachesNobody() {
        let (p, t) = predict("zzqq")
        XCTAssertNil(p.winner, "public.data catch-all does not reach dyn files")
        XCTAssertEqual(p.reason, .noClaim)
        XCTAssertNil(t.winner)
        XCTAssertEqual(t.reason, .dynamicNoThumbnail)
    }

    func testExtensionlessFileGoesToTheCatchAll() {
        let (p, t) = predict("LICENSE-NOT-IN-CATALOG")
        XCTAssertEqual(p.winner?.ext.bundleID, "works.halil.dikiz.plain.preview")
        XCTAssertNil(t.winner, "public.data files are never sent to thumbnail extensions (measured on macOS 27.3)")
        XCTAssertEqual(t.reason, .genericNoThumbnail)
    }

    /// Measured on macOS 27.3: public.data reaches files that are exactly public.data, not everything that conforms to it.
    func testCatchAllClaimDoesNotReachDeclaredTypes() {
        let others = [Self.ext("com.example.all.preview", .preview, ["public.item", "public.content"]),
                      Self.ext("com.example.all.thumbnail", .thumbnail, ["public.data"])]
        // PDF, PNG and Word are internally claimed; MPEG-4 is an audio/video type (normal rules); zip is not listed.
        for (q, reason) in [("pdf", QuickLookPredictor.Reason.appleInternal), ("png", .appleInternal), ("docx", .appleInternal),
                            ("mp4", .builtIn), ("zip", .builtIn)] {
            let (p, t) = predict(q, extra: others)
            XCTAssertNil(p.winner, q)
            XCTAssertEqual(p.reason, reason, q)
            XCTAssertTrue(p.conflicts.isEmpty, q)
            XCTAssertNil(t.winner, q)
            XCTAssertEqual(t.reason, reason, q)
        }
        // Even an exact claim never reaches an internally claimed type; it does reach zip.
        let pdf = Self.ext("com.example.pdf.preview", .preview, ["com.adobe.pdf"])
        XCTAssertNil(predict("pdf", extra: [pdf]).0.winner)
        XCTAssertEqual(predict("pdf", extra: [pdf]).0.reason, .appleInternal)
        let zip = Self.ext("com.example.zip.preview", .preview, ["public.zip-archive"])
        XCTAssertEqual(predict("zip", extra: [zip]).0.winner?.ext.bundleID, "com.example.zip.preview")
    }

    /// A type only Dikiz declares has no built-in viewer to fall back to.
    func testUnclaimedImportIsNotCalledBuiltIn() {
        let imp = ImportedType(identifier: "works.halil.dikiz.xyz", extensions: ["xyz"], conformsTo: ["public.data"])
        let (p, t) = predict("xyz", imports: [imp])
        XCTAssertNil(p.winner)
        XCTAssertEqual(p.reason, .noClaim)
        XCTAssertEqual(t.reason, .noClaim)
    }

    func testDynClaimPreview() {
        let (p, _) = predict("gv")
        XCTAssertEqual(p.winner?.ext.bundleID, "works.halil.dikiz.diagram.preview")
    }

    /// Hydra claims STL exactly and Apple wins an exact tie, for previews and thumbnails.
    func testHydraKeepsSTL() {
        let (p, t) = predict("stl")
        XCTAssertEqual(p.winner?.ext.bundleID, "com.apple.HydraQLPreviewExtension")
        XCTAssertEqual(p.reason, .appleExactClaim)
        XCTAssertEqual(t.winner?.ext.bundleID, "com.apple.HydraQLThumbnailExtension")
        XCTAssertEqual(t.reason, .appleExactClaim)
    }

    /// `pluginkit -e ignore -i com.apple.HydraQLPreviewExtension` hands the preview to us; the thumbnail
    /// agent ignores elections for Apple's extensions, so the thumbnail stays with Hydra.
    func testHydraTakeoverMovesOnlyThePreview() {
        let exts = Self.apple.map { e -> InstalledExtension in
            var c = e
            if c.bundleID.hasPrefix("com.apple.Hydra") { c.election = .disabled }
            return c
        } + Self.dikiz
        let f = facts("stl")
        let p = QuickLookPredictor.preview(for: f, extensions: exts, oracle: Self.oracle)
        XCTAssertEqual(p.winner?.ext.bundleID, "works.halil.dikiz.print3d.preview")
        XCTAssertEqual(p.reason, .mostSpecific)
        let t = QuickLookPredictor.thumbnail(for: f, extensions: exts, oracle: Self.oracle)
        XCTAssertEqual(t.winner?.ext.bundleID, "com.apple.HydraQLThumbnailExtension", "the ignore election does not count")
        let thirdParty = Self.ext("com.example.mesh.thumbnail", .thumbnail, ["public.standard-tesselated-geometry-format"], election: .disabled)
        XCTAssertFalse(QuickLookPredictor.thumbnail(for: f, extensions: [thirdParty], oracle: Self.oracle).candidates.contains { $0.ext == thirdParty },
                       "other apps' elections still count")
    }

    /// The same answers from `AppleQuickLookLists` alone (what Try a File uses, no pluginkit scan).
    func testListsStandInForApplesExtensions() {
        let lists = AppleQuickLookLists.current
        let f = facts("stl")
        let on = QuickLookPredictor.preview(for: f, extensions: lists.appleExtensions(hydraPreviewIgnored: false) + Self.dikiz, oracle: Self.oracle)
        XCTAssertEqual(on.winner?.ext.bundleID, lists.hydraPreviewBundleID)
        let off = QuickLookPredictor.preview(for: f, extensions: lists.appleExtensions(hydraPreviewIgnored: true) + Self.dikiz, oracle: Self.oracle)
        XCTAssertTrue(off.dikizWins)
        let t = QuickLookPredictor.thumbnail(for: f, extensions: lists.appleExtensions(hydraPreviewIgnored: true) + Self.dikiz, oracle: Self.oracle)
        XCTAssertEqual(t.winner?.ext.bundleID, lists.hydraThumbnailBundleID)
        let csv = QuickLookPredictor.thumbnail(for: facts("csv"), extensions: lists.appleExtensions(hydraPreviewIgnored: true) + Self.dikiz,
                                               oracle: Self.oracle)
        XCTAssertEqual(csv.winner?.ext.bundleID, "com.apple.quicklook.thumbnail.OfficeExtension")
    }

    /// Measured on macOS 27.3 with the app registered: an exact claim does not win these previews.
    func testPreviewsAppleKeeps() {
        for id in ["public.plain-text", "public.comma-separated-values-text", "public.svg-image", "com.adobe.pdf", "public.html"] {
            let ours = Self.ext("works.halil.dikiz.data.preview", .preview, [id])
            let p = QuickLookPredictor.preview(for: identifierFacts(id), extensions: [ours], oracle: Self.oracle)
            XCTAssertNil(p.winner, id)
            XCTAssertEqual(p.reason, .appleInternal, id)
            XCTAssertTrue(p.appleWins, id)
            XCTAssertFalse(p.dikizWins, id)
        }
        // .odt: Apple's built-in text generator claims it exactly; it is not an extension and cannot be turned off.
        let odt = Self.ext("works.halil.dikiz.data.preview", .preview, ["org.oasis-open.opendocument.text"])
        let p = QuickLookPredictor.preview(for: facts("odt"), extensions: [odt], oracle: Self.oracle)
        XCTAssertNil(p.winner)
        XCTAssertEqual(p.reason, .appleExactClaim)
        XCTAssertTrue(p.appleWins)
    }

    /// Audio/video types on the internal list still reached Dikiz (.ogg, .flac, TypeScript .ts).
    func testInternalAudioVideoTypesFollowTheNormalRules() {
        let (p, _) = predict("ogg")
        XCTAssertEqual(p.winner?.ext.bundleID, "works.halil.dikiz.media.preview")
        XCTAssertEqual(p.reason, .mostSpecific)
        XCTAssertFalse(AppleQuickLookLists.current.isAlwaysApple("org.xiph.ogg-audio"))
        XCTAssertTrue(AppleQuickLookLists.current.internallyClaimedTypes.contains("org.xiph.ogg-audio"))
    }

    /// Other apps' claims on a supertype are never used: Apple's own supertype claim draws, and the reason says why.
    func testSupertypeOnlyClaimsAreNeverUsed() {
        let parentOnly = Self.ext("works.halil.dikiz.code.preview", .preview, ["public.source-code"])
        let f = facts("pas")
        let p = QuickLookPredictor.preview(for: f, extensions: Self.apple + [parentOnly], oracle: Self.oracle)
        XCTAssertEqual(p.winner?.ext.bundleID, "com.apple.QLPreviewGenerationExtension")
        XCTAssertEqual(p.reason, .supertypeOnly)
        XCTAssertFalse(p.candidates.contains { $0.ext == parentOnly })
        let alone = QuickLookPredictor.preview(for: f, extensions: [parentOnly], oracle: Self.oracle)
        XCTAssertNil(alone.winner)
        XCTAssertEqual(alone.reason, .supertypeOnly)
        let exact = Self.ext("works.halil.dikiz.code.preview", .preview, ["public.source-code", "public.pascal-source"])
        XCTAssertTrue(QuickLookPredictor.preview(for: f, extensions: Self.apple + [exact], oracle: Self.oracle).dikizWins, "listing the subtype works")
    }

    /// The thumbnail agent refuses other apps' thumbnails for key, certificate and database extensions.
    func testForbiddenThumbnailExtensions() {
        let pem = Self.ext("works.halil.dikiz.plain.thumbnail", .thumbnail, ["public.x509-certificate"])
        let pemPreview = Self.ext("works.halil.dikiz.plain.preview", .preview, ["public.x509-certificate"])
        let f = facts("pem")
        let t = QuickLookPredictor.thumbnail(for: f, extensions: [pem], oracle: Self.oracle)
        XCTAssertNil(t.winner)
        XCTAssertEqual(t.reason, .forbiddenThumbnailExtension)
        XCTAssertTrue(QuickLookPredictor.preview(for: f, extensions: [pemPreview], oracle: Self.oracle).dikizWins, "previews are not affected")
        // By the claimed type's own extensions too (a type query has no extension of its own).
        let sqlite = ImportedType(identifier: "works.halil.dikiz.sqlite", extensions: ["sqlite", "sqlite3", "db"], conformsTo: ["public.data"])
        let db = Self.ext("works.halil.dikiz.media.thumbnail", .thumbnail, ["works.halil.dikiz.sqlite"])
        let o = Self.oracle.including([sqlite])
        let tf = TypeFacts.resolve("works.halil.dikiz.sqlite", oracle: o, imports: [sqlite])
        XCTAssertEqual(tf.kind, .identifier)
        let t2 = QuickLookPredictor.thumbnail(for: tf, extensions: [db], oracle: o)
        XCTAssertNil(t2.winner)
        XCTAssertEqual(t2.reason, .forbiddenThumbnailExtension)
        XCTAssertTrue(AppleQuickLookLists.current.forbidsThirdPartyThumbnail(extension: "KEYCHAIN-DB"))
        XCTAssertFalse(AppleQuickLookLists.current.forbidsThirdPartyThumbnail(extension: "sqlite3"))
    }

    func testListsAreConsistent() {
        let l = AppleQuickLookLists.current
        XCTAssertTrue(l.system.contains("27.3"))
        XCTAssertTrue(l.claimedAVTypes.isSubset(of: l.internallyClaimedTypes))
        XCTAssertTrue(l.hydraTakeoverTypes.isSubset(of: Set(l.hydraTypes)))
        for id in ["public.plain-text", "public.comma-separated-values-text", "public.svg-image", "public.html", "com.adobe.pdf"] {
            XCTAssertTrue(l.isAlwaysApple(id), id)
        }
        for id in ["public.json", "net.daringfireball.markdown", "public.xml", "com.apple.property-list", "org.xiph.flac"] {
            XCTAssertFalse(l.isAlwaysApple(id), id)
            XCTAssertTrue(l.externalGeneratorsPreferred.contains(id), id)
        }
        XCTAssertTrue(l.textGeneratorTypes.contains("org.oasis-open.opendocument.text"))
        XCTAssertEqual(l.hydraPreviewBundleID, "com.apple.HydraQLPreviewExtension")
        XCTAssertEqual(l.secureThumbnailClaims.count, 11)
        for e in ["pem", "key", "sqlite", "db", "kdbx", "keychain-db"] { XCTAssertTrue(l.forbidsThirdPartyThumbnail(extension: e), e) }
        let apple = l.appleExtensions(hydraPreviewIgnored: true)
        XCTAssertTrue(apple.allSatisfy { $0.owner == .apple && !$0.isVirtual })
        XCTAssertEqual(apple.first { $0.point == .preview }?.isActive, false)
    }

    func identifierFacts(_ id: String) -> TypeFacts {
        TypeFacts(query: id, kind: .identifier, ext: nil, systemIdentifier: id, identifier: id, isDynamic: false, assumedImport: false,
                  declaredByDikiz: false, entryID: nil, family: nil, previewAppex: nil, thumbnailAppex: nil)
    }

    func testThirdPartyTieIsAConflict() {
        let other = Self.ext("com.example.viewer.preview", .preview, ["public.yaml"], name: "Example Viewer")
        let (p, _) = predict("yaml", extra: [other])
        XCTAssertEqual(p.reason, .tie)
        XCTAssertEqual(p.winner?.ext.owner, .dikiz, "shown as ours but flagged")
        XCTAssertEqual(p.conflicts.map(\.ext.displayName), ["Example Viewer"])
    }

    func testMoreSpecificThirdPartyBeatsUs() {
        let other = Self.ext("com.example.swift.preview", .preview, ["public.swift-source"], name: "Swift Viewer")
        let specific = Self.ext("com.example.md.preview", .preview, ["net.daringfireball.markdown"])
        let general = Self.ext("com.example.text.preview", .preview, ["public.text"])
        let (p, _) = predict("swift", extra: [other])
        XCTAssertEqual(p.reason, .tie)
        let (p2, _) = predict("md", extra: [general])
        XCTAssertTrue(p2.dikizWins, "exact claim beats a supertype claim")
        XCTAssertEqual(p2.conflicts, [], "other apps' supertype claims are never used, so they are no conflict")
        let (p3, _) = predict("md", extra: [specific])
        XCTAssertEqual(p3.reason, .tie)
    }

    func testSupersededExtensionIsIgnored() {
        let old = Self.ext("com.example.viewer.preview", .preview, ["public.yaml"], election: .superseded)
        XCTAssertFalse(old.isActive)
        let (p, _) = predict("yaml", extra: [old])
        XCTAssertEqual(p.reason, .mostSpecific)
        XCTAssertTrue(p.conflicts.isEmpty)
    }

    func testDisabledExtensionIsIgnoredAndDuplicatesAreNotATie() {
        let off = Self.ext("com.example.viewer.preview", .preview, ["public.yaml"], election: .disabled)
        let (p, _) = predict("yaml", extra: [off])
        XCTAssertEqual(p.reason, .mostSpecific)
        XCTAssertTrue(p.dikizWins)
        let copy = Self.ext("works.halil.dikiz.code.preview", .preview, ["public.yaml"], path: "/other/copy.appex")
        let (p2, _) = predict("yaml", extra: [copy])
        XCTAssertEqual(p2.reason, .mostSpecific, "two copies of our own appex are not competitors")
    }

    func testQueryKinds() {
        XCTAssertEqual(facts("md").kind, .fileExtension)
        XCTAssertEqual(facts(".md").kind, .fileExtension)
        XCTAssertEqual(facts(".md").ext, "md")
        XCTAssertEqual(facts("public.json").kind, .identifier)
        XCTAssertEqual(facts("public.json").identifier, "public.json")
        XCTAssertEqual(facts("dyn.ah62d4rv4ge81y8xvse").kind, .identifier)
        XCTAssertEqual(facts("archive.tar.gz").kind, .fileName)
        XCTAssertEqual(facts("archive.tar.gz").ext, "gz")
        XCTAssertEqual(facts("Makefile-NOT-A-REAL-ONE").identifier, "public.data")
        XCTAssertEqual(facts(".somedotfile").kind, .fileName)
        XCTAssertEqual(facts(".somedotfile").identifier, "public.data")
        XCTAssertEqual(facts("  swift \n").query, "swift")
        for q in [".pdf", "PDF", "Docx", ".PNG"] {
            XCTAssertEqual(facts(q).kind, .fileExtension, q)
            XCTAssertNotEqual(facts(q).identifier, "public.data", q)
        }
        for q in [".env", ".env.local", ".envrc", "CHANGELOG", "PDF2"] { XCTAssertEqual(facts(q).kind, .fileName, q) }
        XCTAssertEqual(facts(".env").identifier, "public.data", "the file .env, not the extension env")
        XCTAssertEqual(facts("env").kind, .fileExtension)
    }

    /// Names macOS knows by themselves come from the oracle, in any case.
    func testSystemNamesAreFileNames() {
        var o = Self.oracle
        o.resolveFileName = { ["COPYING": "public.plain-text", "makefile": "public.source-code"][$0] ?? "public.data" }
        for (q, id) in [("COPYING", "public.plain-text"), ("makefile", "public.source-code")] {
            let f = TypeFacts.resolve(q, oracle: o, imports: [])
            XCTAssertEqual(f.kind, .fileName, q)
            XCTAssertEqual(f.identifier, id, q)
        }
        XCTAssertEqual(TypeFacts.resolve("COPYING", oracle: o.memoized(), imports: []).identifier, "public.plain-text")
        XCTAssertEqual(TypeFacts.resolve("COPYING", oracle: o.including([]), imports: []).identifier, "public.plain-text")
    }

    func testCatalogFileNamesRouteLikeTheAppex() throws {
        // Every catalog file name resolves to its catalog entry, as Catalog.entry(for:) does in the appex.
        for e in Catalog.all {
            for name in e.filenames {
                let f = facts(name)
                XCTAssertEqual(f.kind, .fileName, name)
                XCTAssertNotNil(f.entryID, name)
            }
        }
        let first = try XCTUnwrap(Catalog.all.first { !$0.extensions.isEmpty })
        XCTAssertEqual(facts(first.extensions[0]).entryID, Catalog.entry(forExtension: first.extensions[0])?.id)
    }

    func testFuzzQueriesDoNotCrash() {
        var rng = SeededRNG(seed: 42)
        let alphabet = Array("abcXYZ.-_/ $%@(){}\u{0}\u{202E}çğış🙂\n\t")
        let exts = Self.apple + Self.dikiz
        for _ in 0..<400 {
            let q = String((0..<Int.random(in: 0...24, using: &rng)).map { _ in alphabet.randomElement(using: &rng)! })
            let f = TypeFacts.resolve(q, oracle: Self.oracle, imports: [Self.goImport])
            _ = QuickLookPredictor.preview(for: f, extensions: exts, oracle: Self.oracle)
            _ = QuickLookPredictor.thumbnail(for: f, extensions: exts, oracle: Self.oracle)
        }
    }

    /// The same rules with the real UTType database (read-only), for the types measured on macOS 27.3. It reads macOS's own
    /// declarations (and an extension nobody declares), which no installed app changes.
    func testSystemOracleAgreesWithM0ForCoreTypes() {
        let o = TypeOracle.system
        XCTAssertEqual(o.resolveExtension("md"), "net.daringfireball.markdown")
        XCTAssertTrue(o.conforms("public.swift-source", "public.plain-text"))
        XCTAssertFalse(o.conforms("public.yaml", "public.plain-text"), "Apple's TextThumbnail does not cover YAML")
        XCTAssertTrue(o.resolveExtension("zzqq").hasPrefix("dyn."))
        XCTAssertEqual(o.resolveExtension("zzqq"), DynUTI.identifier(forFilenameExtension: "zzqq"))
        let memo = o.memoized()
        XCTAssertEqual(memo.conforms("public.json", "public.text"), o.conforms("public.json", "public.text"))
        XCTAssertEqual(memo.conforms("public.json", "public.text"), o.conforms("public.json", "public.text"))
        XCTAssertTrue(memo.isDeclared("public.json"))
    }

    // MARK: - Against this build's catalog (gen-catalog's Info.plists, this Mac's type database)

    static let generatedInfo = SourceTree.repoRoot.appendingPathComponent("Generated/Info")

    /// Our claims as gen-catalog wrote them (`scripts/gen-catalog` runs before the tests), with the imports.
    func catalogClaims() throws -> DikizClaims {
        let plist = NSDictionary(contentsOf: Self.generatedInfo.appendingPathComponent("Dikiz.plist")) as? [String: Any]
        let imports = ImportedType.from(infoDictionary: try XCTUnwrap(plist, "run scripts/gen-catalog first"))
        return DikizClaims(extensions: ExtensionInventory.virtualDikiz(pluginsDirectory: nil, infoPlistsDirectory: Self.generatedInfo),
                           imports: imports, oracle: Self.thisBuild(imports))
    }

    /// macOS's type database, but this build's imported declarations first: a Dikiz build registered on this Mac (an
    /// older one, with other conformances) cannot answer for them. (`including` defers to a registered declaration, as
    /// the app must: there the registered copy is the running one.)
    static func thisBuild(_ imports: [ImportedType]) -> TypeOracle {
        let byID = Dictionary(imports.map { ($0.identifier, $0) }, uniquingKeysWith: { a, _ in a })
        let base = TypeOracle.system
        func conforms(_ a: String, _ b: String) -> Bool {
            if a == b { return true }
            if let imp = byID[a] { return imp.conformsTo.contains { conforms($0, b) } }
            return base.conforms(a, b)
        }
        return TypeOracle(resolveExtension: base.resolveExtension, resolveFileName: base.resolveFileName, conforms: conforms,
                          isDeclared: { byID[$0] != nil || base.isDeclared($0) },
                          filenameExtensions: { id in byID[id].map { $0.extensions.map { $0.lowercased() } } ?? base.filenameExtensions(id) })
    }

    /// The app's catalog fallback (`ClaimTable`, used by `swift test`, dikiz-render and Diagnostics without a
    /// bundle) lists exactly what gen-catalog writes into each appex: thumbnail lists without `thumbnail_exclude`
    /// and dyn.* ids (`ThumbnailAgentRules.thumbnailClaims`).
    func testClaimTableMirrorsTheGeneratedInfoPlists() throws {
        for appex in Appex.allCases {
            let url = Self.generatedInfo.appendingPathComponent("\(appex.rawValue).plist")
            let data = try XCTUnwrap(try? Data(contentsOf: url), "run scripts/gen-catalog first: \(url.path)")
            let generated = try XCTUnwrap(PluginKitParser.facts(fromPlistData: data), appex.rawValue).supportedTypes
            XCTAssertEqual(Set(ClaimTable.catalogClaims(for: appex)), Set(generated), appex.rawValue)
            if appex.kind == .thumbnail {
                XCTAssertEqual(generated.filter { $0.hasPrefix("dyn.") }, [], appex.rawValue)
            }
        }
        let media = Set(ClaimTable.catalogClaims(for: .mediaThumbnail))
        for id in ["works.halil.dikiz.sqlite", "works.halil.dikiz.db"] {
            XCTAssertFalse(media.contains(id), "\(id) is thumbnail_exclude")
        }
        XCTAssertTrue(media.contains("org.webmproject.webm"), "WebM: Apple draws none (m2), the facts card does")
        XCTAssertTrue(Set(ClaimTable.catalogClaims(for: .dataPreview)).contains("works.halil.dikiz.sqlite"), "the preview keeps it")
    }

    /// The catalog validator and the predictor read one forbidden-extension list (`ThumbnailAgentRules`): no
    /// thumbnail claim of this build is predicted as refused by the agent, and a catalog extension on the list
    /// never reaches a Dikiz thumbnail.
    func testCatalogThumbnailClaimsPassTheAgentRules() throws {
        let lists = AppleQuickLookLists.current
        XCTAssertEqual(lists.thirdPartyThumbnailForbiddenExtensions, ThumbnailAgentRules.forbiddenExtensions)
        let claims = try catalogClaims()
        let o = Self.thisBuild(claims.imports).memoized()
        let exts = ExtensionInventory.virtualDikiz(pluginsDirectory: nil, infoPlistsDirectory: Self.generatedInfo)
            + lists.appleExtensions(hydraPreviewIgnored: false)
        var refused: [String] = []
        var checked = 0
        for e in exts where e.owner == .dikiz && e.point == .thumbnail {
            for id in e.supportedTypes where !QuickLookPredictor.catchAllTypes.contains(id) {
                let t = QuickLookPredictor.thumbnail(for: identifierFacts(id), extensions: exts, oracle: o, lists: lists)
                if t.reason == .forbiddenThumbnailExtension { refused.append("\(e.displayName): \(id)") }
                checked += 1
            }
        }
        XCTAssertEqual(refused, [], "a thumbnail claim the validator should have rejected")
        XCTAssertGreaterThan(checked, 200)
        var forbidden: [String] = []
        for x in Set(Catalog.all.flatMap(\.extensions)) where ThumbnailAgentRules.forbids(extension: x) {
            forbidden.append(x)
            XCTAssertFalse(claims.thumbnailReachable(forType: o.resolveExtension(x), extension: x), x)
        }
        XCTAssertTrue(forbidden.contains("sqlite") && forbidden.contains("keys"), forbidden.sorted().joined(separator: " "))
    }

    /// Types the takeover catalog claims exactly or by dyn id (2026-12-19). Before, `.pas` and `.csh` were
    /// "supertype only" (Apple's preview); now the exact claim reaches Dikiz. dyn claims are preview only.
    func testTakeoverCatalogClaimsReachDikiz() throws {
        let c = try catalogClaims()
        let previews: [(String, Appex)] = [
            ("public.csh-script", .codePreview), ("public.pascal-source", .codePreview), ("com.apple.crashreport", .codePreview),
            ("com.apple.applescript.text", .codePreview), ("public.utf8-plain-text", .plainPreview),
            ("public.utf8-tab-separated-values-text", .dataPreview),
        ]
        for (id, appex) in previews {
            XCTAssertEqual(c.preview(forType: id), appex, id)
            XCTAssertEqual(c.previewReach(forType: id), .dikiz, id)
        }
        XCTAssertTrue(c.thumbnailReachable(forType: "public.pascal-source", extension: "pas"))
        XCTAssertTrue(c.thumbnailReachable(forType: "org.matroska.mka", extension: "mka"), "MediaThumbnail, cover art")
        XCTAssertTrue(c.thumbnailReachable(forType: "org.webmproject.webm", extension: "webm"), "MediaThumbnail, cover art or facts card")
        for x in ["mod", "sum", "work", "test", "keys"] {
            let dyn = DynUTI.identifier(forFilenameExtension: x)
            XCTAssertTrue(Catalog.all.contains { $0.dyn.contains(dyn) && $0.preview == Appex.codePreview.rawValue }, x)
            XCTAssertEqual(c.preview(forType: dyn), .codePreview, x)
            XCTAssertFalse(c.thumbnailReachable(forType: dyn, extension: x), "\(x): dyn types reach no thumbnail extension")
        }
        XCTAssertFalse(c.thumbnailReachable(forType: "works.halil.dikiz.sqlite", extension: "sqlite"))
        XCTAssertEqual(c.preview(forType: "works.halil.dikiz.sqlite"), .dataPreview)
    }

    // MARK: - Against real files

    static func realType(_ name: String, directory: Bool) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("real-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name, isDirectory: directory)
        if directory { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        else { try Data("x\n".utf8).write(to: url) }
        return try XCTUnwrap(DikizLog.contentTypeIdentifier(of: url), name)
    }

    /// Every catalog extension and file name resolves to what Finder reports for a real file, or
    /// for a real folder when only the folder form has a declared type (.xcodeproj, .kext). Both sides ask this Mac's
    /// type database, so the test checks the oracle against Finder, whatever apps are installed.
    func testResolutionMatchesRealFilesForTheWholeCatalog() throws {
        let o = TypeOracle.system
        var wrong: [String] = []
        var bundles = 0
        for x in Set(Catalog.all.flatMap(\.extensions) + ["xcodeproj", "xcworkspace", "framework", "bundle", "appex", "plugin",
                                                          "kext", "xcarchive", "dsym", "app", "rtfd", "pdf", "docx", "pkg"]) {
            let file = try Self.realType("f.\(x)", directory: false)
            var expected = file
            if file.hasPrefix("dyn.") || x == "app" {
                let dir = try Self.realType("d.\(x)", directory: true)
                if UTType(dir)?.isDeclared == true, dir != "public.folder" { expected = dir; bundles += 1 }
            }
            let got = o.resolveExtension(x)
            if got != expected { wrong.append("\(x): \(got), real \(expected)") }
        }
        for n in Set(Catalog.all.flatMap(\.filenames) + ["README", "LICENSE", "COPYING", "INSTALL", "Makefile", ".env", ".env.local",
                                                         "CHANGELOG", "go.mod", "CMakeLists.txt"]) {
            let f = TypeFacts.resolve(n, oracle: o, imports: [])
            let real = try Self.realType(n, directory: false)
            if f.kind != .fileName || f.systemIdentifier != real { wrong.append("\(n): \(f.systemIdentifier) (\(f.kind)), real \(real)") }
        }
        XCTAssertEqual(wrong, [])
        XCTAssertGreaterThanOrEqual(bundles, 8, "bundle folders are resolved as folders")
        XCTAssertEqual(o.resolveExtension("app"), "com.apple.application-bundle")
        XCTAssertEqual(TypeFacts.resolve("Foo.app", oracle: o, imports: []).identifier, "com.apple.application-bundle")
    }

    func testSystemNameLookupLeavesNothingBehindAndSurvivesOddNames() throws {
        let tmp = FileManager.default.temporaryDirectory
        // Other test processes share the folder: only what is new and stays is ours.
        func leftovers() throws -> Set<String> { Set(try FileManager.default.contentsOfDirectory(atPath: tmp.path).filter { $0.hasPrefix("dikiz-type-") }) }
        let before = try leftovers()
        for n in ["", ".", "..", "a/b", "../x", "a\u{0}b", String(repeating: "x", count: 300), "a:b", "çğ🙂", " "] {
            XCTAssertFalse(TypeOracle.system.resolveFileName(n).isEmpty, n)
        }
        var new = try leftovers().subtracting(before)
        for _ in 0..<20 where !new.isEmpty { usleep(100_000); new.formIntersection(try leftovers()) }
        XCTAssertEqual(new, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("x").path))
    }
}
