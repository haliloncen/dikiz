import AppKit
import Core
import Highlight
import RenderKit
import SecretSniff
import TextCore
import TypeCatalog

/// View factory for the PlainPreview catch-all (public.data, public.unix-executable, plain
/// text, `.nfo`). Order:
/// 1. not a regular file / empty → small card;
/// 2. secret by name or location → fixed card, nothing read;
/// 3. read 64 KB; secret by content → fixed card;
/// 4. binary → format card (Mach-O, ELF, PE, magic-byte name) + hex dump of the first 64 KB;
/// 5. text → read up to 2 MB, secret check again on everything shown, decode (UTF-8, BOM,
///    UTF-16, CP1254 Turkish, CP437 for `.nfo`), `.env` values masked (setting), colour by
///    file name/shebang (Highlight grammar) or ignore-pattern colouring, status bar with
///    encoding, line ending, size and the "showing the first N of M" band. Text in front of a
///    binary payload (self-extracting installer) is shown up to the payload.
/// Never throws for content reasons: Quick Look has no fallback to another extension.
public enum PlainPreview {
    static let log = DikizLog(appex: .plainPreview)

    @MainActor
    public static func makeView(for input: PreviewInput) async throws -> NSView {
        let doc = try document(for: input)
        return view(for: doc, input: input)
    }

    // MARK: - Model (headless, testable)

    enum Document {
        case card(title: String, subtitle: String?, rows: [PlainRow], kind: CardView.Kind)
        case secret(reason: String, size: Int64)
        case binary(info: BinaryInfo, hex: String, shownBytes: Int64, totalBytes: Int64)
        case text(PlainText, fileName: String, masked: Int?, style: TextStyle)
    }

    enum TextStyle: Equatable { case plain, code, patterns }

    static func document(for input: PreviewInput) throws -> Document {
        let url = input.url
        let name = url.lastPathComponent
        guard FileReading.isRegularFile(url) else {
            return .card(title: PlainStrings.notRegularFile, subtitle: nil, rows: [], kind: .unsupported)
        }
        let total = FileReading.size(of: url) ?? 0
        if case .secret(let reason) = SecretSniff.checkName(name, path: url.path) {
            return .secret(reason: reason, size: total)
        }
        if total == 0 {
            return .card(title: PlainStrings.emptyFile, subtitle: nil, rows: [PlainRow(PlainStrings.size, PlainStrings.exactBytes(0))], kind: .info)
        }
        let head: Data
        do {
            head = try log.interval("plain.read") { try FileReading.prefix(of: url, maxBytes: TextSniffer.sniffBytes) }
        } catch {
            return .card(title: PlainStrings.unreadable, subtitle: nil, rows: [PlainRow(PlainStrings.size, PlainStrings.exactBytes(total))], kind: .error)
        }
        if case .secret(let reason) = SecretSniff.checkContent(head, fileName: name) {
            return .secret(reason: reason, size: total)
        }
        let envDialect = input.settings.maskEnvValues ? EnvMasking.dialect(forFileName: name) : nil
        func binary() -> Document {
            // A hex dump would show the values of an env file (a vim swap file, NUL bytes); with the
            // env setting off it shows them, like the text.
            envDialect != nil ? .secret(reason: "name", size: total)
                : binaryDocument(head: head, total: total, url: url, maskCredentials: EnvMasking.dialect(forFileName: name) == nil)
        }
        var payload = TextSniffer.binaryStart(head)
        let script = head.starts(with: [0x23, 0x21]) && (payload ?? 0) > 0 // "#!" stub shorter than 8 KB
        if payload == 0 || (TextSniffer.looksBinary(head) && !script) { return binary() }
        var data = head
        if payload == nil, total > Int64(head.count) {
            data = (try? FileReading.prefix(of: url, maxBytes: Limits.textShownBytesWhenHuge)) ?? head
            if case .secret(let reason) = SecretSniff.checkContent(data, fileName: name) {
                return .secret(reason: reason, size: total)
            }
            payload = TextSniffer.binaryStart(data)
        }
        if let payload { data = data.prefix(payload) }
        let truncated = Int64(data.count) < total
        guard var text = log.interval("plain.decode", {
            TextSniffer.decode(data, fileName: name, truncated: truncated, totalBytes: total,
                               xattrEncoding: TextDecoding.xattrEncoding(of: url))
        }) else {
            return binary()
        }
        text.binaryFollows = payload != nil
        var masked: Int?
        // TextMasking: the entry point CodePreview and the thumbnails use, with the same language.
        // Env files follow the env setting; every other secret value (sensitive assignments in
        // shell startup files, tokens, URL passwords, config keys) is always hidden here.
        if let result = TextMasking.mask(text.text, fileName: name, languageID: maskingLanguage(name, text.text)) {
            if case .env = result.format {
                if envDialect != nil { text.text = result.text; masked = result.maskedValues }
            } else if result.maskedValues > 0 {
                text.text = result.text
                masked = result.maskedValues
            }
        }
        let style: TextStyle
        if NameRouting.isPatternFile(name) { style = .patterns }
        else if PlainColouring.shouldColour(text.text, fileName: name) { style = .code }
        else { style = .plain }
        return .text(text, fileName: name, masked: masked, style: style)
    }

    /// The Highlight language for the file, as CodePreview and the thumbnails name it.
    static func maskingLanguage(_ name: String, _ text: String) -> String {
        CodeLanguages.languageID(forFileName: name, content: CodeLanguages.contentHead(text, fileName: name))
    }

    /// Format card and hex dump. The ASCII column goes through `TextMasking` like any text (a
    /// `.bash_history` or a note with NUL bytes after a crash): credentials are dotted out byte for
    /// byte, a structured secret (YAML keys, VPN keys) shows the secret card.
    static func binaryDocument(head: Data, total: Int64, url: URL, maskCredentials: Bool = true) -> Document {
        let shown = head.prefix(HexDump.maxBytes)
        var hidden: [Range<Int>] = []
        if maskCredentials {
            switch TextMasking.hexMask([UInt8](shown), fileName: url.lastPathComponent) {
            case .none: break
            case .ranges(let r): hidden = r
            case .secret: return .secret(reason: "credentials", size: total)
            }
        }
        let info = log.interval("plain.inspect") { BinaryInspector.inspect(head: head, fileSize: total, url: url) }
        return .binary(info: info, hex: HexDump.format(shown, hidden: hidden), shownBytes: Int64(shown.count), totalBytes: total)
    }

    // MARK: - Status line

    static func status(for text: PlainText, masked: Int?) -> String {
        var parts = [text.encodingName]
        if text.lineEnding != .none { parts.append(text.lineEnding.rawValue) }
        parts.append(PlainStrings.byteString(text.totalBytes))
        if let masked, masked > 0 { parts.append(PlainStrings.valuesMasked) }
        var s = parts.joined(separator: " · ")
        if text.truncated {
            s += " — " + PlainStrings.showingFirst(text.readBytes, of: text.totalBytes)
            if text.binaryFollows { s += " · " + PlainStrings.restIsBinary }
        }
        return s
    }

    static func status(shownBytes: Int64, totalBytes: Int64) -> String {
        totalBytes > shownBytes ? PlainStrings.showingFirst(shownBytes, of: totalBytes) : PlainStrings.byteString(totalBytes)
    }

    // MARK: - Views

    @MainActor
    static func view(for doc: Document, input: PreviewInput) -> NSView {
        let view = contentView(for: doc, input: input)
        // A fixed theme beats the system appearance; without this the window's appearance would
        // recolour the view as soon as it is attached.
        switch input.settings.theme {
        case .system: break
        case .light, .dark: pin(view, to: input.settings.theme == .dark ? .darkAqua : .aqua)
        }
        return view
    }

    @MainActor
    private static func pin(_ view: NSView, to name: NSAppearance.Name) {
        guard let appearance = NSAppearance(named: name) else { return }
        view.appearance = appearance
        // A card has no background of its own: dark text colours on the light panel (or the
        // reverse) would be unreadable.
        guard view is CardView else { return }
        view.wantsLayer = true
        appearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    @MainActor
    private static func contentView(for doc: Document, input: PreviewInput) -> NSView {
        let fontSize = CGFloat(input.settings.codeFontSize)
        let dark = isDark(input.settings)
        switch doc {
        case .card(let title, let subtitle, let rows, let kind):
            return CardView(title: title, subtitle: subtitle, rows: rows.map { CardView.Row($0.key, $0.value) }, kind: kind)
        case .secret(let reason, let size):
            return CardView(title: SecretSniff.cardTitle, subtitle: SecretSniff.cardSubtitle, rows: [
                CardView.Row(PlainStrings.reason, SecretSniff.describe(reason: reason)),
                CardView.Row(PlainStrings.size, PlainStrings.exactBytes(size)),
            ], kind: .withheld)
        case .binary(let info, let hex, let shown, let total):
            let text = BinaryDocument.attributed(info: info, hex: hex, fontSize: fontSize)
            return PlainDocumentView(status: status(shownBytes: shown, totalBytes: total), text: text, dark: dark, wraps: false)
        case .text(let text, let fileName, let masked, let style):
            let shown = TextSniffer.foldLongLines(text.text) ?? text.text
            let make: @Sendable (Bool) -> NSAttributedString = { dark in
                colour(shown, style: style, fileName: fileName, fontSize: fontSize, dark: dark)
            }
            let statusText = status(for: text, masked: masked)
            // Large coloured text: colour the head now (first content), the rest in the background.
            if style == .code, let cut = headCut(shown) {
                let head = String(shown[..<cut]), tail = String(shown[cut...])
                let first = NSMutableAttributedString(attributedString: colour(head, style: style, fileName: fileName, fontSize: fontSize, dark: dark))
                first.append(PlainColouring.plain(tail, fontSize: fontSize))
                let view = PlainDocumentView(status: statusText, text: first, dark: dark)
                view.colourInBackground(make)
                return view
            }
            var recolour: ((Bool) -> NSAttributedString)?
            if style == .code { recolour = make }
            return PlainDocumentView(status: statusText, text: make(dark), dark: dark, recolour: recolour)
        }
    }

    /// Coloured synchronously before the first content; the rest follows in the background.
    static let headColourBytes = 48 * 1024

    /// Line boundary near `headColourBytes`, or nil when the whole text is small enough.
    static func headCut(_ text: String) -> String.Index? {
        let utf8 = text.utf8
        guard utf8.count > headColourBytes * 2 else { return nil }
        var i = utf8.index(utf8.startIndex, offsetBy: headColourBytes)
        while i < utf8.endIndex, utf8[i] != 10 { i = utf8.index(after: i) }
        guard i < utf8.endIndex else { return nil }
        let next = utf8.index(after: i)
        return next.samePosition(in: text)
    }

    static func colour(_ text: String, style: TextStyle, fileName: String, fontSize: CGFloat, dark: Bool) -> NSAttributedString {
        log.interval("plain.colour") {
            switch style {
            case .plain: return PlainColouring.plain(text, fontSize: fontSize)
            case .patterns: return IgnoreColouring.attributed(text, fontSize: fontSize)
            case .code:
                return PlainColouring.codeColoured(text, fileName: fileName, fontSize: fontSize, dark: dark)
                    ?? PlainColouring.plain(text, fontSize: fontSize)
            }
        }
    }

    @MainActor
    static func isDark(_ settings: SharedSettings) -> Bool {
        switch settings.theme {
        case .dark: return true
        case .light: return false
        case .system: return NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
    }
}
