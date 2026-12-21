import AppKit
import Core
import RenderKit
import SecretSniff
import TextCore

/// View factory for the DiagramPreview appex: SVG/SVGZ, draw.io,
/// Excalidraw, Graphviz, Lottie/dotLottie and Rive. Parsing and layout run off the main
/// thread under a deadline; failures show a card (or the source for text formats) instead
/// of throwing, because Quick Look has no fallback extension.
public enum DiagramPreview {
    static let log = DikizLog(category: "diagram")

    @MainActor
    public static func makeView(for input: PreviewInput) async throws -> NSView {
        let url = input.url
        let started = Date()
        let deadline = started.addingTimeInterval(Limits.previewFirstContentBudget * 0.7)
        if SecretSniff.check(url: url).isSecret {
            return secretCard()
        }
        guard let format = DiagramFormat.detect(url: url) else {
            return CardView(title: url.lastPathComponent, subtitle: L10n.t("Unsupported diagram format."), kind: .unsupported)
        }
        let fileSize = FileReading.size(of: url) ?? 0
        do {
            switch format {
            case .svg, .svgz:
                return try await SVGSupport.makeView(url: url) { failureView(url: url, format: format, error: $0) }
            case .drawio:
                try checkSize(fileSize, DrawIO.maxFileBytes)
                let pages = try await UILanguage.detached(priority: .userInitiated) {
                    try DrawIO.pages(from: try FileReading.mapped(url, maxBytes: DrawIO.maxFileBytes), deadline: deadline)
                }.value
                if pages.contains(where: { isSecret($0.scene, name: $0.name, url: url) }) { return secretCard() }
                return drawIOView(pages)
            case .excalidraw:
                try checkSize(fileSize, Excalidraw.maxFileBytes)
                let scene = try await UILanguage.detached(priority: .userInitiated) {
                    try Excalidraw.scene(from: try FileReading.mapped(url, maxBytes: Excalidraw.maxFileBytes), deadline: deadline)
                }.value
                if isSecret(scene, url: url) { return secretCard() }
                let info = scene.isEmpty ? L10n.t("Empty diagram") : ([L10n.n(scene.elementCount, "%d elements")] + scene.notes).joined(separator: " · ")
                // l10n-scan: off (a product name)
                return DiagramDocumentView(title: "Excalidraw", info: info, tabs: [.init(title: L10n.t("Diagram")) { SceneCanvas(scene: scene.maskingTexts()) }])
                // l10n-scan: on
            case .graphviz:
                return try await graphvizView(url: url, deadline: deadline)
            case .lottie:
                return try LottieSupport.makeView(url: url)
            case .rive:
                return try riveCard(url: url, fileSize: fileSize)
            }
        } catch {
            log.logger.notice("diagram render failed format=\(format.rawValue, privacy: .public) error=\(String(describing: error), privacy: .public)")
            return failureView(url: url, format: format, error: error)
        }
    }

    /// The decoded texts a scene draws hold a secret (a key in a draw.io value written with
    /// `&#10;`, or inside a compressed page, is invisible to the raw-byte check).
    static func isSecret(_ scene: DiagramScene, name: String = "", url: URL) -> Bool {
        SecretSniff.checkShown(text: name + "\n" + scene.shownText, fileName: url.lastPathComponent).isSecret
    }

    @MainActor
    static func secretCard() -> NSView { CardView(title: SecretSniff.cardTitle, subtitle: SecretSniff.cardSubtitle, kind: .withheld) }

    static func checkSize(_ size: Int64, _ max: Int64) throws {
        if size > max { throw SVGSupport.SVGError.tooLarge(size) }
    }

    @MainActor
    static func drawIOView(_ pages: [DrawIO.Page]) -> NSView {
        let shapes = pages.map(\.scene.elementCount).reduce(0, +)
        var info = pages.count > 1 ? L10n.n(pages.count, "%d pages") + " · " : ""
        info += L10n.n(shapes, "%d shapes")
        let notes = Set(pages.flatMap(\.scene.notes))
        if !notes.isEmpty { info += " · " + notes.sorted().joined(separator: " · ") }
        // Page names are file text shown in the page buttons and the pull-down: masked like every text viewer.
        let tabs = pages.map { page in
            DiagramDocumentView.Tab(title: page.name.isEmpty ? L10n.t("(unnamed)") : TextMasking.label(page.name)) { SceneCanvas(scene: page.scene.maskingTexts()) }
        }
        return DiagramDocumentView(title: "draw.io", info: info, tabs: tabs)
    }

    /// DOT text → parse → layout (off main). Big graphs show the source with a note.
    @MainActor
    static func graphvizView(url: URL, deadline: Date) async throws -> NSView {
        guard let decoded = try TextDecoding.read(url, maxBytes: Graphviz.maxSourceBytes) else { throw DOTParser.DOTError.notDOT }
        let text = decoded.text
        if SecretSniff.checkShown(text: text, fileName: url.lastPathComponent).isSecret { return secretCard() }
        let outcome = try await UILanguage.detached(priority: .userInitiated) { () throws -> Graphviz.Outcome in
            try Graphviz.render(text, deadline: deadline)
        }.value
        var info = L10n.f("%d nodes, %d edges", outcome.nodes, outcome.edges)
        let source = DiagramDocumentView.Tab(title: L10n.t("Source")) {
            let v = MonospacedTextView()
            v.setPlainText(SourceText.folded(SourceText.masked(text, url: url, format: .graphviz)))
            return v
        }
        guard let scene = outcome.scene else {
            info += " · " + (outcome.note ?? "")
            // l10n-scan: off (a product name)
            return DiagramDocumentView(title: "Graphviz", info: info, tabs: [source])
            // l10n-scan: on
        }
        info += " · " + L10n.t("Layout is approximate (built-in engine, not Graphviz).")
        if outcome.htmlTables { info += " · " + L10n.t("Tables in HTML labels are shown as plain text.") }
        if let note = outcome.note { info += " · " + note }
        // l10n-scan: off (a product name)
        return DiagramDocumentView(title: "Graphviz", info: info,
        // l10n-scan: on
                                   tabs: [.init(title: L10n.t("Diagram")) { SceneCanvas(scene: scene.maskingTexts()) }, source], pages: false)
    }

    @MainActor
    static func riveCard(url: URL, fileSize: Int64) throws -> NSView {
        let data = try FileReading.prefix(of: url, maxBytes: 64 * 1024 * 1024)
        let rive = try RiveFile.parse(data, deadline: Date().addingTimeInterval(1))
        var rows: [CardView.Row] = [
            .init(L10n.t("Format version"), "\(rive.major).\(rive.minor)"),
        ]
        if !rive.artboards.isEmpty {
            let list = rive.artboards.prefix(8).map { a -> String in
                var s = a.name.flatMap { $0.isEmpty ? nil : TextMasking.label($0) } ?? L10n.t("(unnamed)")
                if let w = a.width, let h = a.height, w > 0, h > 0 { s += " (\(Num.display(w)) × \(Num.display(h)))" }
                return s
            }
            rows.append(.init(L10n.t("Artboards"), list.joined(separator: ", ") + (rive.artboards.count > 8 || !rive.complete ? " …" : "")))
        }
        if rive.complete || rive.animations > 0 { rows.append(.init(L10n.t("Animations"), "\(rive.animations)")) }
        if rive.complete || rive.stateMachines > 0 { rows.append(.init(L10n.t("State machines"), "\(rive.stateMachines)")) }
        rows.append(.init(L10n.t("File size"), L10n.bytes(fileSize)))
        return CardView(title: L10n.t("Rive animation"), subtitle: L10n.t("No Rive runtime is bundled; showing file details."), rows: rows)
    }

    @MainActor
    static func failureView(url: URL, format: DiagramFormat, error: Error) -> NSView {
        let message = L10n.t("Could not render this file") + ": \(error)"
        if let text = SourceText.read(url, format: format) {
            if SecretSniff.checkShown(text: text, fileName: url.lastPathComponent).isSecret { return secretCard() }
            let v = MonospacedTextView()
            v.setPlainText(SourceText.folded(SourceText.masked(text, url: url, format: format)))
            return BannerView(message: message + " " + L10n.t("Showing the source instead."), content: v)
        }
        return CardView(title: url.lastPathComponent, subtitle: message, kind: .error)
    }
}

/// The text behind a text-based format, for the Source tab and the failure view.
enum SourceText {
    static let maxBytes = 2 * 1024 * 1024
    static let maxLine = 2000

    /// The source with tokens, URL passwords and sensitive values masked like every text viewer
    /// (`TextMasking`; key files never get here, `SecretSniff.checkShown` shows the secret card).
    /// JSON formats are read as JSON (sensitive keys), the rest as plain text (XML elements and
    /// assignments in labels).
    static func masked(_ text: String, url: URL, format: DiagramFormat) -> String {
        let language: String
        switch format {
        case .excalidraw, .lottie: language = "json"
        case .svg, .svgz, .drawio, .graphviz, .rive: language = "plaintext"
        }
        return TextMasking.mask(text, fileName: url.lastPathComponent, languageID: language)?.text ?? text
    }

    static func read(_ url: URL, format: DiagramFormat) -> String? {
        switch format {
        case .rive: return nil
        case .svgz, .svg:
            guard let raw = try? FileReading.mapped(url, maxBytes: SVGSupport.maxFileBytes), Inflate.isGzip(raw) else { break }
            return (try? SVGSupport.unpack(raw)).flatMap { TextDecoding.decode($0.prefix(maxBytes), truncated: $0.count > maxBytes)?.text }
        case .lottie: // .lottie is a ZIP, .json is text
            guard let head = try? FileReading.prefix(of: url, maxBytes: 4), !head.starts(with: [0x50, 0x4b]) else { return nil }
        case .drawio, .excalidraw, .graphviz: break
        }
        return (try? TextDecoding.read(url, maxBytes: maxBytes))??.text
    }

    /// Minified files are one huge line, which the text view lays out for seconds: break it up.
    static func folded(_ text: String) -> String {
        var out: [Substring] = []
        var changed = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.utf8.count > maxLine else { out.append(line); continue }
            var rest = line
            while !rest.isEmpty { out.append(rest.prefix(maxLine)); rest = rest.dropFirst(maxLine) }
            changed = true
        }
        return changed ? out.joined(separator: "\n") : text
    }
}

/// Graphviz pipeline shared by preview and thumbnail.
enum Graphviz {
    static let maxSourceBytes = 4 * 1024 * 1024

    struct Outcome {
        var scene: DiagramScene?
        var nodes = 0
        var edges = 0
        var note: String?
        var htmlTables = false
    }

    static func render(_ text: String, deadline: Date?) throws -> Outcome {
        let graph = try DOTParser.parse(text)
        var out = Outcome()
        out.nodes = graph.nodes.count
        out.edges = graph.edges.count
        do {
            let result = try DOTLayout.layout(graph, deadline: deadline)
            out.scene = result.scene
            out.htmlTables = DOTLayout.hasHTMLTables(graph)
            if result.truncated { out.note = L10n.t("Layout stopped at the time limit; result is simplified.") }
        } catch DOTLayout.LayoutError.tooLarge(let n) {
            out.note = L10n.f("Graph too large to lay out (%d nodes); showing the source.", n)
        } catch DOTLayout.LayoutError.timeLimit {
            out.note = L10n.t("Layout took too long; showing the source.")
        }
        return out
    }
}
