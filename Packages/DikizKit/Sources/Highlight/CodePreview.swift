import AppKit
import Core
import RenderKit
import SecretSniff
import SwiftHighlight
import TextCore

/// Everything the preview view needs, built off the main thread.
struct PreparedCode: @unchecked Sendable {
    var document: CodeDocument
    var palette: CodePalette
    var index: LineIndex
    var colourer: Colourer
    var chunks: ColourChunks
    /// ANSI colours and diff corrections, sorted by location (applied over syntax colours).
    var overlays: [StyledRun]
    /// Colours for the first chunk, so the first screen appears coloured.
    var firstChunkRuns: [StyledRun]?
    /// Widest line in display columns (sizes the non-wrapping text view).
    var maxColumns: Int
    /// Room for the square before each colour literal.
    var swatchKern: CGFloat
    var maxSwatchesPerLine: Int
    /// The blocks that can be closed; nil when they are still to be looked for (`findFolds`).
    var folds: [Fold]?

    /// Reads the whole text (~70 ms per MB), so longer files do it after they are on the screen.
    func findFolds(shouldStop: () -> Bool = { false }) -> [Fold] {
        var wrapped: [Bool] = []
        if case let .mapped(_, continuation) = document.lineNumbers { wrapped = continuation }
        return FoldScanner.folds(text: colourer.text, index: index, language: colourer.language, languageID: document.languageID,
                                 wrapped: wrapped, shouldStop: shouldStop)
    }
}

/// View factory for the CodePreview appex: coloured code with line numbers,
/// info bar, big-file policy, pretty-printed minified JSON/XML, masked .env values,
/// ANSI log colours, coloured diffs, summaries for scenes/outlines/lockfiles.
public enum CodePreview {
    enum Loaded: @unchecked Sendable {
        case code(PreparedCode)
        case secret
        case binary(String?, Int64)
        case transportStream(MPEGTS.Info?, Int64)
    }

    @MainActor
    public static func makeView(for input: PreviewInput) async throws -> NSView {
        let url = input.url
        let entry = input.catalogEntryID
        let settings = input.settings
        let mode: CodePalette.Mode = settings.theme == .light ? .light : (settings.theme == .dark ? .dark : .adaptive)
        let fontSize = CGFloat(min(32, max(8, settings.codeFontSize)))
        let loaded = try await UILanguage.detached(priority: .userInitiated) { () throws -> Loaded in
            try load(url: url, catalogEntryID: entry, maskEnvValues: settings.maskEnvValues, mode: mode, fontSize: fontSize)
        }.value
        let view: NSView
        switch loaded {
        case .secret:
            view = CardView(title: SecretSniff.cardTitle, subtitle: SecretSniff.cardSubtitle, kind: .withheld)
        case let .binary(kind, size):
            view = CardView(title: L10n.binaryTitle, subtitle: "\(url.lastPathComponent) · \(L10n.binarySubtitle)",
                            rows: [CardView.Row(L10n.kind, kind.map(L10n.t) ?? "—"), CardView.Row(L10n.size, L10n.mb(size))], kind: .unsupported)
        case let .transportStream(info, size):
            var rows = [CardView.Row(L10n.size, L10n.mb(size))]
            if let info {
                rows.append(CardView.Row(L10n.packets, "\(L10n.fmt(info.packets)) × \(info.packetSize) B"))
                if !info.streams.isEmpty { rows.append(CardView.Row(L10n.streams, info.streams.map(L10n.t).joined(separator: ", "))) }
            }
            view = CardView(title: L10n.videoTitle, subtitle: "\(url.lastPathComponent) · \(L10n.videoSubtitle)", rows: rows)
        case let .code(prepared):
            view = CodePreviewView(prepared: prepared, showLineNumbers: settings.showLineNumbers)
        }
        switch mode {
        case .light: view.appearance = NSAppearance(named: .aqua)
        case .dark: view.appearance = NSAppearance(named: .darkAqua)
        case .adaptive: break
        }
        return view
    }

    static func load(url: URL, catalogEntryID: String?, maskEnvValues: Bool, mode: CodePalette.Mode, fontSize: CGFloat) throws -> Loaded {
        switch try CodeDocument.load(url: url, catalogEntryID: catalogEntryID, maskEnvValues: maskEnvValues) {
        case .secret: return .secret
        case let .binary(kind, size): return .binary(kind, size)
        case let .transportStream(info, size): return .transportStream(info, size)
        case let .document(doc): return .code(prepare(doc, palette: CodePalette(mode: mode, fontSize: fontSize)))
        }
    }

    /// Builds the line index, colourer, overlays and first-screen colours for a document.
    static func prepare(_ doc: CodeDocument, palette: CodePalette) -> PreparedCode {
        let ns = doc.text as NSString
        let index = doc.lineIndex ?? LineIndex(ns)
        let colourer = Colourer(text: ns, index: index, language: CodeLanguages.language(doc.languageID), palette: palette)
        var overlays: [StyledRun] = []
        for run in doc.ansiRuns where !run.style.isPlain {
            let attrs = palette.ansiAttributes(run.style)
            if !attrs.isEmpty { overlays.append(StyledRun(range: run.range, attributes: attrs)) }
        }
        if doc.isDiff { overlays += diffOverlays(doc.diffLines, text: ns, index: index, palette: palette) }
        overlays.sort { $0.range.location < $1.range.location }
        let chunks = ColourChunks(index)
        let first = doc.colourMode == .none ? nil : colourer.runs(lines: chunks.lines(0))
        var prepared = PreparedCode(document: doc, palette: palette, index: index, colourer: colourer, chunks: chunks, overlays: overlays, firstChunkRuns: first,
                            maxColumns: LineIndex.maxColumns(ns), swatchKern: ceil(palette.font.pointSize * 1.15),
                            maxSwatchesPerLine: maxPerLine(doc.swatches, index: index), folds: [])
        // Files that are not coloured as a whole (over 2 MB) have no blocks to close.
        if doc.colourMode == .full, !FoldScanner.style(for: doc.languageID).isEmpty {
            prepared.folds = index.length <= Limits.foldsBeforeFirstScreen ? prepared.findFolds() : nil
        }
        return prepared
    }

    /// The diff grammar sees single lines, so it takes a deleted `-- comment` for a file header and
    /// `- item` in a commit message for a deletion. `lines` knows better.
    private static func diffOverlays(_ lines: [DiffStats.LineKind], text: NSString, index: LineIndex, palette: CodePalette) -> [StyledRun] {
        var plain = palette.baseAttributes
        plain[.backgroundColor] = NSColor.clear
        var runs: [StyledRun] = []
        for line in 0..<min(lines.count, index.count) {
            let kind = lines[line], start = index.starts[line]
            guard start < text.length, kind == .added || kind == .deleted || kind == .other else { continue }
            let sign = text.character(at: start)
            guard sign == 43 || sign == 45 else { continue }
            if kind == .other {
                runs.append(StyledRun(range: index.contentRange(of: line, in: text), attributes: plain))
            } else if start + 2 < text.length, text.character(at: start + 1) == sign, text.character(at: start + 2) == sign {
                runs.append(StyledRun(range: index.contentRange(of: line, in: text), attributes: palette.attributes(for: kind == .added ? .inserted : .deleted)))
            }
        }
        return runs
    }

    private static func maxPerLine(_ swatches: [CodeDocument.Swatch], index: LineIndex) -> Int {
        var widest = 0, count = 0, line = -1
        for s in swatches {
            let l = index.line(containing: s.range.location)
            count = l == line ? count + 1 : 1
            line = l
            widest = max(widest, count)
        }
        return widest
    }
}
