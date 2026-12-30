import Core
import RenderKit
import TypeCatalog
import XCTest
@testable import DikizHost

final class DiagnosticsReportTests: XCTestCase {
    static let goImport = PredictorTests.goImport

    func syntheticReport(settings: SharedSettings = SharedSettings(), extra: [InstalledExtension] = []) -> DiagnosticsReport {
        let inv = ExtensionInventory(extensions: PredictorTests.apple + extra)
        // Dikiz not registered: the virtual (catalog-like) set stands in for it.
        return DiagnosticsReport.make(queries: ["md", "txt", "swift", "yaml", "go", "zzqq", "stl", "yaml", ""],
                                      inventory: inv, oracle: PredictorTests.oracle, imports: [Self.goImport],
                                      settings: settings, assumeInstalled: true,
                                      virtualDikiz: PredictorTests.dikiz.map { var e = $0; e.isVirtual = true; return e })
    }

    func testRowsStatusesAndSummary() throws {
        let r = syntheticReport()
        XCTAssertEqual(r.rows.map(\.facts.query), ["md", "txt", "swift", "yaml", "go", "zzqq", "stl"], "deduplicated, blanks dropped")
        func row(_ q: String) throws -> DiagnosticsRow { try XCTUnwrap(r.rows.first { $0.facts.query == q }) }
        XCTAssertEqual(try row("md").previewStatus, Catalog.entry(forExtension: "md")?.preview == nil ? .notClaimed : .ours)
        XCTAssertEqual(try row("txt").previewStatus, Catalog.entry(forExtension: "txt")?.preview == nil ? .notClaimed : .lost)
        XCTAssertEqual(try row("zzqq").previewStatus, .notClaimed)
        XCTAssertTrue(try row("go").facts.assumedImport)
        let s = r.reachSummary
        XCTAssertGreaterThan(s.claimed, 0)
        XCTAssertLessThanOrEqual(s.reached, s.claimed)
    }

    func testFamilySwitchShowsAsOff() throws {
        var settings = SharedSettings()
        settings.disabledFamilies = ["markdown"]
        let r = syntheticReport(settings: settings)
        let md = try XCTUnwrap(r.rows.first { $0.facts.query == "md" })
        if Catalog.entry(forExtension: "md")?.preview == "MarkdownPreview" { XCTAssertEqual(md.previewStatus, .off) }
    }

    func testConflictsAreListed() throws {
        let other = PredictorTests.ext("com.example.viewer.preview", .preview, ["public.yaml"], name: "Example Viewer")
        let r = syntheticReport(extra: [other])
        let yaml = try XCTUnwrap(r.rows.first { $0.facts.query == "yaml" })
        XCTAssertEqual(yaml.conflicts, ["Example Viewer"])
        if Catalog.entry(forExtension: "yaml")?.preview != nil { XCTAssertEqual(yaml.previewStatus, .conflict) }
    }

    /// Routing in the catalog is not enough: the appex must really claim the resolved type
    /// (.ts videos are excluded from thumbnails), and any Dikiz winner counts as reached.
    func testClaimsAndStatusUseTheRealPlists() {
        let o = PredictorTests.oracle
        func facts(_ id: String, system: String? = nil) -> TypeFacts {
            TypeFacts(query: "q", kind: .fileExtension, ext: "q", systemIdentifier: system ?? id, identifier: id,
                      isDynamic: id.hasPrefix("dyn."), assumedImport: false, declaredByDikiz: false, entryID: "x", family: "code",
                      previewAppex: "CodePreview", thumbnailAppex: "TextThumbnail")
        }
        let exts = PredictorTests.dikiz
        XCTAssertEqual(DiagnosticsReport.claimed("CodePreview", facts("public.swift-source"), exts, o), "CodePreview")
        XCTAssertNil(DiagnosticsReport.claimed("TextThumbnail", facts("public.mpeg-2-transport-stream"), exts, o), "excluded type")
        XCTAssertEqual(DiagnosticsReport.claimed("CodePreview", facts(DynUTI.identifier(forFilenameExtension: "go")), exts, o), "CodePreview", "dyn claim")
        XCTAssertEqual(DiagnosticsReport.claimed("Print3DPreview", facts("public.swift-source"), PredictorTests.apple, o), "Print3DPreview",
                       "appex not in the inventory keeps the catalog routing")

        let plain = QuickLookPredictor.preview(for: facts("public.data"), extensions: exts, oracle: o)
        XCTAssertEqual(DiagnosticsReport.status(plain, routed: nil, settings: SharedSettings()), .ours, "Dockerfile reaches PlainPreview")
        var off = SharedSettings()
        off.disabledFamilies = ["plain"]
        XCTAssertEqual(DiagnosticsReport.status(plain, routed: nil, settings: off), .off)
        let txt = QuickLookPredictor.preview(for: facts("public.plain-text"), extensions: PredictorTests.apple + exts, oracle: o)
        XCTAssertEqual(DiagnosticsReport.status(txt, routed: "PlainPreview", settings: SharedSettings()), .lost)
        XCTAssertEqual(DiagnosticsReport.status(txt, routed: nil, settings: SharedSettings()), .notClaimed)
    }

    /// A point the catalog leaves out on purpose is never "ours", even if one of our claims matches.
    func testUnroutedPointsAreNotOurs() {
        let o = PredictorTests.oracle
        let yaml = TypeFacts(query: "yaml", kind: .fileExtension, ext: "yaml", systemIdentifier: "public.yaml", identifier: "public.yaml",
                             isDynamic: false, assumedImport: false, declaredByDikiz: false, entryID: "x", family: "code",
                             previewAppex: "CodePreview", thumbnailAppex: nil)
        let t = QuickLookPredictor.thumbnail(for: yaml, extensions: PredictorTests.dikiz, oracle: o)
        XCTAssertTrue(t.dikizWins)
        XCTAssertEqual(DiagnosticsReport.status(t, routed: nil, settings: SharedSettings()), .notClaimed)
        XCTAssertEqual(DiagnosticsReport.status(t, routed: "TextThumbnail", settings: SharedSettings()), .ours)
    }

    /// The questions users ask first, with this Mac's extensions and our real claims.
    ///
    /// This Mac: it scans pluginkit and asks this Mac's type database by design (the fixed-tree cases are above;
    /// docs/ci.md, "Which Swift tests run").
    func testLiveAnswersForCommonTypesOnThisMac() throws {
        let info = SourceTree.repoRoot.appendingPathComponent("Generated/Info")
        let plist = NSDictionary(contentsOf: info.appendingPathComponent("Dikiz.plist")) as? [String: Any]
        // pluginkit took over 10 s on GitHub's machine once; without its list no extension of Apple's is known.
        let inventory = ExtensionInventory.scanSystem(timeout: 60)
        XCTAssertEqual(inventory.errors, [])
        let report = DiagnosticsReport.make(
            queries: ["pdf", ".pdf", "PDF", "png", "jpg", "heic", "docx", "xlsx", "pptx", "mp4", "mov", "mp3", "pages", "key", "html",
                      "id_rsa", "kubeconfig", "zip", "dmg", "app", "jar", "Dockerfile", "README"],
            inventory: inventory, oracle: TypeOracle.system.memoized(), imports: ImportedType.from(infoDictionary: plist),
            settings: SharedSettings(), assumeInstalled: true,
            virtualDikiz: ExtensionInventory.virtualDikiz(pluginsDirectory: nil, infoPlistsDirectory: info))
        func row(_ q: String) throws -> DiagnosticsRow { try XCTUnwrap(report.rows.first { $0.facts.query == q }, q) }
        for q in ["pdf", ".pdf", "png", "jpg", "heic", "docx", "xlsx", "pptx", "mp4", "mov", "mp3", "pages", "key", "html"] {
            let r = try row(q)
            XCTAssertFalse(r.preview.dikizWins, q)
            XCTAssertFalse(r.thumbnail.dikizWins, q)
            XCTAssertEqual(r.previewStatus, .notClaimed, q)
            if r.preview.winner == nil { XCTAssertEqual(DiagnosticsReport.winnerText(r.preview), L10n.text(.winnerBuiltIn), q) }
        }
        XCTAssertNil(report.rows.first { $0.facts.query == "PDF" }, "same query as pdf")
        for q in ["id_rsa", "kubeconfig", "zip", "dmg", "app", "jar"] where try row(q).facts.thumbnailAppex == nil {
            XCTAssertNotEqual(try row(q).thumbnailStatus, .ours, "no thumbnail is routed for \(q)")
        }
        for q in ["id_rsa", "kubeconfig", "Dockerfile"] {
            XCTAssertNil(try row(q).thumbnail.winner, q)
            XCTAssertEqual(try row(q).preview.winner?.ext.bundleID, Appex.plainPreview.bundleIdentifier, q)
        }
        XCTAssertEqual(try row("README").preview.winner?.ext.owner, .apple, "README is public.plain-text")
    }

    /// Golden Markdown of a fully synthetic report (no catalog, no system state involved).
    func testMarkdownGolden() {
        func facts(_ q: String, _ id: String, entry: String?, p: String?, t: String?, assumed: Bool = false) -> TypeFacts {
            TypeFacts(query: q, kind: .fileExtension, ext: q, systemIdentifier: assumed ? "dyn.ah62d4rv4ge80s52" : id, identifier: id,
                      isDynamic: id.hasPrefix("dyn."), assumedImport: assumed, declaredByDikiz: assumed, entryID: entry,
                      family: entry == nil ? nil : "code", previewAppex: p, thumbnailAppex: t)
        }
        let o = PredictorTests.oracle.including([Self.goImport])
        var virtuals = PredictorTests.dikiz.map { e -> InstalledExtension in var c = e; c.isVirtual = true; return c }
        virtuals[0].displayName = "Dikiz Code Preview"
        virtuals[4].displayName = "Dikiz Text Thumbnails"
        let other = PredictorTests.ext("com.example.viewer.preview", .preview, ["public.yaml"], name: "Example Viewer")
        let exts = PredictorTests.apple + virtuals + [other]
        let rows = [
            facts("swift", "public.swift-source", entry: "code-swift", p: "CodePreview", t: "TextThumbnail"),
            facts("yaml", "public.yaml", entry: "code-yaml", p: "CodePreview", t: "TextThumbnail"),
            facts("go", "org.golang.golang", entry: "code-go", p: "CodePreview", t: "TextThumbnail", assumed: true),
            facts("zzqq", DynUTI.identifier(forFilenameExtension: "zzqq"), entry: nil, p: nil, t: nil),
        ].map { f -> DiagnosticsRow in
            let p = QuickLookPredictor.preview(for: f, extensions: exts, oracle: o)
            let t = QuickLookPredictor.thumbnail(for: f, extensions: exts, oracle: o)
            return DiagnosticsRow(facts: f, preview: p, thumbnail: t,
                                  previewStatus: DiagnosticsReport.status(p, routed: f.previewAppex, settings: SharedSettings()),
                                  thumbnailStatus: DiagnosticsReport.status(t, routed: f.thumbnailAppex, settings: SharedSettings()))
        }
        let report = DiagnosticsReport(rows: rows, inventory: ExtensionInventory(extensions: Array(exts.prefix(3)) + [other]), assumeInstalled: true)
        XCTAssertNil(Golden.checkText(report.markdown(), golden: SourceTree.goldenDir.appendingPathComponent("diagnostics-report.md")))
    }

    /// Full catalog against this Mac's real extensions (read-only), timed.
    ///
    /// This Mac: pluginkit, this Mac's type database and a time budget, by design (docs/ci.md, "Which Swift
    /// tests run").
    func testLiveCatalogReportAndBudgetOnThisMac() throws {
        let inv = ExtensionInventory.scanSystem()
        let queries = TypeFacts.catalogQueries()
        XCTAssertGreaterThan(queries.count, 50)
        var report: DiagnosticsReport?
        let ms = medianMs(runs: 5) {
            report = DiagnosticsReport.make(queries: queries, inventory: inv, oracle: TypeOracle.system.memoized(), imports: [],
                                            settings: SharedSettings(), assumeInstalled: true,
                                            virtualDikiz: ExtensionInventory.virtualDikiz(pluginsDirectory: nil))
        }
        let r = try XCTUnwrap(report)
        let s = r.reachSummary
        print("diagnostics: \(queries.count) queries, \(inv.extensions.count) extensions, median \(String(format: "%.1f", ms)) ms; reach \(s.reached)/\(s.claimed)")
        XCTAssertEqual(r.rows.count, queries.count)
        // The supertype lookup is only a shortcut: asking about every claim gives the same answers.
        var plainOracle = TypeOracle.system
        plainOracle.supertypes = nil
        let sample = queries.enumerated().filter { $0.offset % 4 == 0 }.map(\.element)
        let imports = [Self.goImport, ImportedType(identifier: "works.halil.dikiz.sqlite", extensions: ["sqlite", "db"], conformsTo: ["public.database"])]
        func rows(_ o: TypeOracle) -> [DiagnosticsRow] {
            DiagnosticsReport.make(queries: sample + ["go", "sqlite"], inventory: inv, oracle: o.memoized(), imports: imports, settings: SharedSettings(),
                                   assumeInstalled: true, virtualDikiz: ExtensionInventory.virtualDikiz(pluginsDirectory: nil)).rows
        }
        XCTAssertEqual(rows(.system), rows(plainOracle))
        XCTAssertLessThan(ms, 1_000, "full-catalog diagnostics should stay interactive")
        // Facts measured on macOS 27.3 that must hold whatever the catalog adds:
        if let txt = r.rows.first(where: { $0.facts.query == "txt" }) { XCTAssertEqual(txt.preview.winner?.ext.owner, .apple) }
        if let yaml = r.rows.first(where: { $0.facts.query == "yaml" }), yaml.facts.thumbnailAppex != nil {
            XCTAssertEqual(yaml.thumbnail.winner?.ext.owner, .dikiz, "YAML thumbnails reach us")
        }
        XCTAssertFalse(r.markdown().contains("/Users/"), "report never includes paths")
    }
}
