import AppKit
import Core
import Foundation
import RenderKit
import WebKit

/// SVG and SVGZ. Preview: WebKit renders the SVG as an `<img>` (SVG-as-image never runs
/// scripts and never loads external resources), with a native CoreSVG rendering shown first
/// so the preview has content before WebKit's helpers are up. Thumbnail: CoreSVG via NSImage.
public enum SVGSupport {
    /// Largest file we read (compressed or not) and largest inflated SVGZ.
    public static let maxFileBytes: Int64 = 48 * 1024 * 1024
    public static let maxInflatedBytes = 96 * 1024 * 1024

    public enum SVGError: Error, CustomStringConvertible, Equatable {
        case notSVG, badGzip, tooLarge(Int64)
        /// Not well-formed XML (first error at this line) and nothing could be drawn.
        case malformed(Int)
        /// Copies of copies: not even WebKit gets through it in time.
        case tooComplex
        case notRendered
        public var description: String {
            switch self {
            case .notSVG: return L10n.t("Not an SVG file.")
            case .badGzip: return L10n.t("Compressed SVG could not be unpacked.")
            case .tooLarge(let n): return L10n.f("File is too large to render (%@).", L10n.bytes(n))
            case .malformed(let line): return L10n.f("The SVG is not well-formed XML (line %d).", line)
            case .tooComplex: return L10n.t("This drawing is too complex to render.")
            case .notRendered: return L10n.t("The SVG could not be rendered.")
            }
        }
    }

    /// SVG bytes of the file; gzip (SVGZ) is unpacked whatever the extension says.
    public static func load(_ url: URL) throws -> Data {
        let size = FileReading.size(of: url) ?? 0
        if size > maxFileBytes { throw SVGError.tooLarge(size) }
        let raw = try FileReading.mapped(url, maxBytes: maxFileBytes)
        return try decode(raw)
    }

    /// Unpacked, and UTF-8 when the file is UTF-16 (CoreSVG and our own tag scan read bytes).
    public static func decode(_ raw: Data) throws -> Data {
        let data = utf8(try unpack(raw))
        // The scan finds ordinary and slightly broken files; the XML parser anything unusual.
        guard rootTag(in: data) != nil || SVGInspector.inspect(data, deadline: Date().addingTimeInterval(1)).rootIsSVG else { throw SVGError.notSVG }
        return data
    }

    static func unpack(_ raw: Data) throws -> Data {
        guard Inflate.isGzip(raw) else { return raw }
        do { return try Inflate.gunzip(raw, maxOutput: maxInflatedBytes) } catch { throw SVGError.badGzip }
    }

    private static func utf8(_ data: Data) -> Data {
        let head = [UInt8](data.prefix(4))
        guard head.count == 4 else { return data }
        let encoding: String.Encoding
        switch (head[0], head[1], head[2], head[3]) {
        case (0xff, 0xfe, 0, 0), (0, 0, 0xfe, 0xff): encoding = .utf32
        case (0xff, 0xfe, _, _), (0xfe, 0xff, _, _): encoding = .utf16
        case (0x3c, 0, _, 0): encoding = .utf16LittleEndian
        case (0, 0x3c, 0, _): encoding = .utf16BigEndian
        default: return data
        }
        guard var text = String(data: data, encoding: encoding) else { return data }
        if text.hasPrefix("\u{feff}") { text.removeFirst() }
        if text.hasPrefix("<?xml"), let end = text.range(of: "?>") {
            text.replaceSubrange(text.startIndex..<end.upperBound, with: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        }
        return Data(text.utf8)
    }

    /// The `<svg ...>` start tag (attributes), skipping the XML declaration, comments and DOCTYPE.
    /// A namespace prefix (`<svg:svg>`) is fine; with text before the root the first `<svg` counts.
    static func rootTag(in data: Data) -> String? {
        let head = Substring(String(decoding: data.prefix(256 * 1024), as: UTF8.self))
        var rest = head
        while let open = rest.firstIndex(of: "<") {
            rest = rest[open...]
            let end: Range<Substring.Index>?
            if rest.hasPrefix("<!--") { end = rest.range(of: "-->") }
            else if rest.hasPrefix("<?") { end = rest.range(of: "?>") }
            else if rest.hasPrefix("<!") {
                // <!DOCTYPE svg ... [ <!ENTITY ...> ]>
                let close = rest.firstIndex(of: ">"), subset = rest.firstIndex(of: "[")
                end = subset.map { s in close.map { s < $0 } ?? true } == true ? rest.range(of: #"\]\s*>"#, options: .regularExpression) : close.map { $0..<rest.index(after: $0) }
            } else { break }
            guard let end else { return nil }
            rest = rest[end.upperBound...]
        }
        if rest.hasPrefix("<") {
            let name = rest.dropFirst().prefix { !$0.isWhitespace && $0 != ">" && $0 != "/" }
            if name.lowercased() == "svg" || name.lowercased().hasSuffix(":svg") { return tagBody(rest.dropFirst(1 + name.count)) }
        }
        guard let range = head.range(of: "<svg", options: [.caseInsensitive]) else { return nil }
        let after = head[range.upperBound...]
        guard let first = after.first, first.isWhitespace || first == ">" || first == "/" else { return nil }
        return tagBody(after)
    }

    private static func tagBody(_ s: Substring) -> String? {
        s.firstIndex(of: ">").map { String(s[..<$0]) }
    }

    static func attribute(_ name: String, in tag: String) -> String? {
        // name="value" or name='value' with a word boundary before the name.
        let scalars = Array(tag)
        let key = Array(name)
        var i = 0
        while i + key.count < scalars.count {
            if Array(scalars[i..<(i + key.count)]) == key, i == 0 || scalars[i - 1].isWhitespace {
                var j = i + key.count
                while j < scalars.count && scalars[j].isWhitespace { j += 1 }
                if j < scalars.count && scalars[j] == "=" {
                    j += 1
                    while j < scalars.count && scalars[j].isWhitespace { j += 1 }
                    guard j < scalars.count else { return nil }
                    let q = scalars[j]
                    if q == "\"" || q == "'" {
                        var k = j + 1
                        while k < scalars.count && scalars[k] != q { k += 1 }
                        return String(scalars[(j + 1)..<min(k, scalars.count)])
                    }
                }
            }
            i += 1
        }
        return nil
    }

    static func length(_ s: String?) -> CGFloat? {
        guard var v = s?.trimmingCharacters(in: .whitespaces).lowercased(), !v.isEmpty, !v.hasSuffix("%") else { return nil }
        var factor: CGFloat = 1
        for (unit, f) in [("px", 1.0), ("pt", 4.0 / 3), ("pc", 16.0), ("mm", 96 / 25.4), ("cm", 96 / 2.54), ("in", 96.0), ("em", 16.0), ("ex", 8.0)] where v.hasSuffix(unit) {
            factor = CGFloat(f); v = String(v.dropLast(unit.count)); break
        }
        guard let d = Num.parse(v), d > 0 else { return nil }
        return d * factor
    }

    /// Intrinsic size from width/height, else from the viewBox.
    public static func intrinsicSize(of data: Data) -> CGSize? {
        guard let tag = rootTag(in: data) else { return nil }
        let w = length(attribute("width", in: tag)), h = length(attribute("height", in: tag))
        var vb: CGSize?
        if let box = attribute("viewBox", in: tag) {
            let n = box.split(whereSeparator: { $0.isWhitespace || $0 == "," }).compactMap { Num.parse(String($0)) }
            if n.count == 4, n[2] > 0, n[3] > 0 { vb = CGSize(width: n[2], height: n[3]) }
        }
        func size(_ w: CGFloat, _ h: CGFloat) -> CGSize {
            CGSize(width: Num.clamp(w, 0.001...Num.maxCoordinate), height: Num.clamp(h, 0.001...Num.maxCoordinate))
        }
        switch (w, h, vb) {
        case let (w?, h?, _): return size(w, h)
        case let (w?, nil, vb?): return size(w, w * vb.height / vb.width)
        case let (nil, h?, vb?): return size(h * vb.width / vb.height, h)
        case let (nil, nil, vb?): return vb
        default: return nil
        }
    }

    /// CoreSVG rendering (NSImage's SVG representation).
    public static func image(from data: Data) -> NSImage? {
        guard let image = NSImage(data: data), image.isValid, image.size.width > 0, image.size.height > 0 else { return nil }
        return image
    }

    /// The SVG as the renderers get it: `data:` pictures that would take too much memory are smaller or grey
    /// (`omitted` counts those). nil when such a picture cannot be replaced.
    static func drawable(_ svg: Data) -> (data: Data, omitted: Int)? {
        var pictures = EmbeddedPictures(bytes: Limits.pictureMaxBytes)
        return pictures.limitSVG(svg).map { ($0, pictures.omitted) }
    }

    // MARK: Preview

    /// HTML page for WebKit: the SVG as a data: image, fitted to the window over a checkerboard.
    public static func html(for svg: Data) -> String {
        let b64 = svg.base64EncodedString()
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
        <style>
        html,body{margin:0;height:100%;overflow:hidden}
        body{display:flex;align-items:center;justify-content:center;
        background:conic-gradient(#fff 25%,#f0f0f0 0 50%,#fff 0 75%,#f0f0f0 0) 0 0/16px 16px}
        img{width:calc(100vw - 32px);height:calc(100vh - 32px);object-fit:contain}
        </style></head><body><img alt="" src="data:image/svg+xml;base64,\(b64)"></body></html>
        """
    }

    // Cost limits (`SVGInspector.Facts`, one unit is about 10 µs). Measured: WebKit paints plain
    // shapes as fast as CoreSVG, but long or stroked paths 5 to 20 times slower, so it only gets
    // light files; heavy ones are drawn once by CoreSVG in the background.

    /// Thumbnails: about 1 s at most.
    static let maxThumbnailCost = 100_000
    /// Previews drawn by CoreSVG: about 12 s at most, shown when ready.
    static let maxNativeCost = 600_000
    /// WebKit takes over from CoreSVG up to this cost ...
    static let maxWebCost = 30_000
    /// ... and gets this much when CoreSVG cannot do it (many filters).
    static let maxWebOnlyCost = 300_000
    /// After this the native picture, or else the source, stays.
    static let renderTimeout: TimeInterval = 20

    /// Drawing time also grows with the bitmap, so heavy files get a smaller one.
    static func previewPixels(cost: Int) -> CGSize {
        let side = Num.clamp(1600 * (10_000 / CGFloat(max(cost, 1))).squareRoot(), 600...1600)
        return CGSize(width: side, height: side)
    }

    /// - onFailure: builds the view that replaces ours when no renderer produced a picture.
    @MainActor
    public static func makeView(url: URL, onFailure: @escaping @MainActor (Error) -> NSView) async throws -> NSView {
        let quick = Limits.previewFirstContentBudget * 0.25
        let (svg, facts, trial, first) = try await UILanguage.detached(priority: .userInitiated) { () throws -> (Data, SVGInspector.Facts, SVGTrial?, SVGTrial.Outcome?) in
            guard let svg = drawable(try load(url))?.data else { throw SVGError.tooComplex }
            let facts = SVGInspector.inspect(svg, deadline: Date().addingTimeInterval(quick))
            guard facts.complete, facts.cost <= maxNativeCost else { return (svg, facts, nil, nil) }
            let trial = SVGTrial(svg, pixels: previewPixels(cost: facts.cost))
            return (svg, facts, trial, trial.wait(quick))
        }.value
        // WebKit shows a broken-image icon for XML it cannot parse.
        let web = facts.complete && facts.wellFormed && facts.webCost <= (trial == nil ? maxWebOnlyCost : maxWebCost)
        let failure: SVGError = facts.wellFormed ? .tooComplex : .malformed(facts.errorLine)
        if trial == nil, !web { throw failure }
        if case .noPicture? = first, !web { throw facts.wellFormed ? SVGError.notRendered : failure }

        let view = SVGPreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        view.onFailure = onFailure
        if let first { view.show(first) }
        if !view.hasNative { view.showPlaceholder(L10n.t("Rendering…")) }
        if trial == nil || first != nil, !web { return view }
        view.work = Task { @MainActor [weak view] in
            if let trial, first == nil {
                let late = await trial.result(within: renderTimeout)
                if let late { view?.show(late) }
                if !web, view?.hasNative == false { view?.fail(late == nil ? .tooComplex : facts.wellFormed ? .notRendered : failure) }
            }
            guard web else { return }
            // WebKit (CSS, text on paths, animation) takes over from the native picture when
            // ready. The short delay keeps fast arrow-key browsing from starting a web process
            // per file.
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard view != nil, !Task.isCancelled else { return }
            let page = await UILanguage.detached(priority: .userInitiated) { html(for: svg) }.value
            await view?.startWebKit(html: page)
        }
        return view
    }

    // MARK: Thumbnail

    /// - pixels: the bitmap size the thumbnail is drawn at.
    public static func thumbnail(url: URL, maximumSize: CGSize, pixels: CGSize) throws -> ThumbnailDrawing? {
        guard let (svg, omitted) = drawable(try load(url)), omitted == 0 else { return nil }
        let facts = SVGInspector.inspect(svg, deadline: Date().addingTimeInterval(Limits.thumbnailBudget * 0.3))
        guard facts.complete, facts.cost <= maxThumbnailCost else { return nil }
        guard let drawn = SVGTrial(svg, pixels: pixels).wait(Limits.thumbnailBudget * 0.6) else { return nil }
        // The trial's pixels are used as they are: drawing again at another size might hang after all.
        let picture: CGImage, imageSize: CGSize
        switch drawn {
        case .fast(let image, let pixels): (picture, imageSize) = (pixels, image.size)
        case .slow(let pixels, let size): (picture, imageSize) = (pixels, size)
        case .noPicture: return nil
        }
        let natural = intrinsicSize(of: svg) ?? imageSize
        let scale = min(maximumSize.width / natural.width, maximumSize.height / natural.height)
        let size = CGSize(width: max(1, floor(natural.width * scale)), height: max(1, floor(natural.height * scale)))
        return ThumbnailDrawing(contextSize: size, badge: nil) { ctx in
            ctx.interpolationQuality = .high
            ctx.draw(picture, in: CGRect(origin: .zero, size: size))
            return true
        }
    }
}
