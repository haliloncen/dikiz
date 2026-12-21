import AppKit
import RenderKit

/// Draws one image aspect-fit over a checkerboard (for transparency). Pixel art is scaled by
/// whole factors with nearest-neighbour sampling so pixels stay crisp.
public final class CheckerImageView: NSView {
    public var image: CGImage? { didSet { needsDisplay = true } }
    public var pixelArt = false
    public var checker = true
    public var placeholder: String?
    public var caption: String?

    public init(image: CGImage?, pixelArt: Bool = false, checker: Bool = true, placeholder: String? = nil, caption: String? = nil) {
        self.image = image; self.pixelArt = pixelArt; self.checker = checker; self.placeholder = placeholder; self.caption = caption
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    public override var isOpaque: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ctx.setFillColor((dark ? NSColor(calibratedWhite: 0.16, alpha: 1) : NSColor(calibratedWhite: 0.94, alpha: 1)).cgColor)
        ctx.fill(bounds)
        let captionHeight: CGFloat = caption == nil ? 0 : 22
        let area = bounds.insetBy(dx: 16, dy: 16).offsetBy(dx: 0, dy: captionHeight / 2)
        let fitArea = NSRect(x: area.minX, y: area.minY, width: area.width, height: max(1, area.height - captionHeight))
        guard let image, fitArea.width > 2, fitArea.height > 2 else {
            if let placeholder { drawCentered(placeholder, in: bounds, size: 13, color: .secondaryLabelColor) }
            return
        }
        let rect = Self.fit(CGSize(width: image.width, height: image.height), in: fitArea, integral: pixelArt)
        if checker && image.alphaInfo != .none && image.alphaInfo != .noneSkipLast && image.alphaInfo != .noneSkipFirst {
            ctx.saveGState()
            ctx.clip(to: rect)
            let a = dark ? NSColor(calibratedWhite: 0.24, alpha: 1) : NSColor.white
            let b = dark ? NSColor(calibratedWhite: 0.30, alpha: 1) : NSColor(calibratedWhite: 0.86, alpha: 1)
            ctx.setFillColor(a.cgColor); ctx.fill(rect)
            ctx.setFillColor(b.cgColor)
            let s: CGFloat = 8
            var y = rect.minY, row = 0
            while y < rect.maxY {
                var x = rect.minX + (row % 2 == 0 ? 0 : s)
                while x < rect.maxX { ctx.fill(CGRect(x: x, y: y, width: s, height: s)); x += 2 * s }
                y += s; row += 1
            }
            ctx.restoreGState()
        }
        ctx.interpolationQuality = pixelArt ? .none : .high
        ctx.draw(image, in: rect)
        ctx.setStrokeColor((dark ? NSColor(calibratedWhite: 0.35, alpha: 1) : NSColor(calibratedWhite: 0.78, alpha: 1)).cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(rect.insetBy(dx: -0.5, dy: -0.5))
        if let caption {
            drawCentered(caption, in: NSRect(x: bounds.minX, y: bounds.minY + 6, width: bounds.width, height: 18), size: 11, color: .secondaryLabelColor)
        }
    }

    /// Aspect-fit rectangle; pixel art uses whole scale factors when the image is enlarged.
    public static func fit(_ size: CGSize, in area: CGRect, integral: Bool) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        var scale = min(area.width / size.width, area.height / size.height)
        if integral && scale >= 1 { scale = floor(scale) }
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: floor(area.midX - w / 2), y: floor(area.midY - h / 2), width: floor(w), height: floor(h))
    }

    private func drawCentered(_ text: String, in rect: NSRect, size: CGFloat, color: NSColor) {
        let p = NSMutableParagraphStyle(); p.alignment = .center
        let s = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: color, .paragraphStyle: p])
        let h = s.boundingRect(with: rect.size, options: [.usesLineFragmentOrigin]).height
        s.draw(with: NSRect(x: rect.minX + 8, y: rect.midY - h / 2, width: rect.width - 16, height: h), options: [.usesLineFragmentOrigin])
    }
}

/// A grid of page images with labels (InDesign pages).
public final class ImageGridView: NSView {
    public let images: [CGImage]
    public let labels: [String]

    public init(images: [CGImage], labels: [String]) {
        self.images = images; self.labels = labels
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    public override var isOpaque: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ctx.setFillColor((dark ? NSColor(calibratedWhite: 0.16, alpha: 1) : NSColor(calibratedWhite: 0.94, alpha: 1)).cgColor)
        ctx.fill(bounds)
        guard !images.isEmpty else { return }
        let n = images.count
        let area = bounds.insetBy(dx: 12, dy: 12)
        // Pick the column count that gives the largest cells.
        var best = (cols: 1, cell: CGFloat(0))
        for cols in 1...n {
            let rows = Int(ceil(Double(n) / Double(cols)))
            let cw = area.width / CGFloat(cols), ch = area.height / CGFloat(rows)
            let side = min(cw, ch - 16)
            if side > best.cell { best = (cols, side) }
        }
        let cols = best.cols, rows = Int(ceil(Double(n) / Double(cols)))
        let cw = area.width / CGFloat(cols), ch = area.height / CGFloat(rows)
        ctx.interpolationQuality = .high
        for (i, img) in images.enumerated() {
            let c = i % cols, r = i / cols
            let cell = CGRect(x: area.minX + CGFloat(c) * cw, y: area.maxY - CGFloat(r + 1) * ch, width: cw, height: ch)
            let imgArea = CGRect(x: cell.minX + 6, y: cell.minY + 18, width: cell.width - 12, height: max(1, cell.height - 24))
            let rect = CheckerImageView.fit(CGSize(width: img.width, height: img.height), in: imgArea, integral: false)
            ctx.setFillColor(NSColor.white.cgColor); ctx.fill(rect)
            ctx.draw(img, in: rect)
            ctx.setStrokeColor((dark ? NSColor(calibratedWhite: 0.35, alpha: 1) : NSColor(calibratedWhite: 0.78, alpha: 1)).cgColor)
            ctx.stroke(rect.insetBy(dx: -0.5, dy: -0.5))
            if i < labels.count {
                let p = NSMutableParagraphStyle(); p.alignment = .center
                NSAttributedString(string: labels[i], attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: p])
                    .draw(in: NSRect(x: cell.minX, y: cell.minY + 2, width: cell.width, height: 14))
            }
        }
    }
}

/// Scrollable, selectable, read-only rich text (TextKit 1 so image attachments draw offscreen).
/// With `readingWidth` the text column is centred and at most that wide.
/// Only the visible part is laid out before the first paint; the rest follows in short steps on
/// the main run loop (a full TextKit layout of a 120,000-character document takes about 0.7 s).
/// With `wraps: false` lines keep their length and the view also scrolls sideways (sheets).
public final class TextPanelView: NSScrollView {
    public let textView: NSTextView
    public var readingWidth: CGFloat?
    public var horizontalInset: CGFloat = 16
    public let wraps: Bool

    public init(attributed: NSAttributedString, readingWidth: CGFloat? = nil, background: NSColor = .textBackgroundColor, wraps: Bool = true) {
        let tv = NSTextView(usingTextLayoutManager: false)
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = true
        tv.drawsBackground = true
        tv.backgroundColor = background
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = false // the size is set here (see `fitSize`)
        if wraps {
            tv.autoresizingMask = [.width]
            tv.textContainer?.widthTracksTextView = true
        } else {
            tv.autoresizingMask = []
            tv.textContainer?.widthTracksTextView = false
            tv.textContainer?.size = NSSize(width: Self.unwrappedWidth, height: .greatestFiniteMagnitude)
        }
        tv.textContainerInset = NSSize(width: 16, height: 14)
        textView = tv
        self.readingWidth = readingWidth
        self.wraps = wraps
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        hasVerticalScroller = true
        hasHorizontalScroller = !wraps
        autohidesScrollers = true
        borderType = .noBorder
        drawsBackground = true
        backgroundColor = background
        documentView = tv
        // After `documentView`: attaching a filled text view lays the whole text out at once.
        tv.textStorage?.setAttributedString(wraps ? attributed : Self.leftAligned(attributed))
    }

    private static let unwrappedWidth: CGFloat = 1_000_000

    /// In a container this wide, centred or right-to-left paragraphs would start far off screen.
    private static func leftAligned(_ s: NSAttributedString) -> NSAttributedString {
        let out = NSMutableAttributedString(attributedString: s)
        s.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: s.length)) { v, range, _ in
            let p = ((v as? NSParagraphStyle) ?? .default).mutableCopy() as! NSMutableParagraphStyle
            p.alignment = .left
            p.baseWritingDirection = .leftToRight
            out.addAttribute(.paragraphStyle, value: p, range: range)
        }
        return out
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    private var scrolledToTop = false
    static let layoutStep = 4_000
    public private(set) var laidOutCharacters = 0
    private var laidOutWidth: CGFloat = -1
    private var stepScheduled = false
    private var textLength: Int { textView.textStorage?.length ?? 0 }

    /// Lays out the next `layoutStep` characters.
    private func layOutNextStep() {
        guard let lm = textView.layoutManager else { return }
        let next = min(textLength, laidOutCharacters + Self.layoutStep)
        lm.ensureLayout(forCharacterRange: NSRange(location: 0, length: next))
        laidOutCharacters = next
    }

    /// Sets the document size: exact when everything is laid out, the height estimated until then.
    private func fitSize() {
        guard let lm = textView.layoutManager, let tc = textView.textContainer else { return }
        let rect = lm.usedRect(for: tc)
        let width = wraps ? contentSize.width : max(contentSize.width, ceil(rect.maxX + 2 * textView.textContainerInset.width))
        var used = rect.height
        if laidOutCharacters < textLength { used *= CGFloat(textLength) / CGFloat(max(1, laidOutCharacters)) }
        // Set the whole frame: growing only the size can leave a negative origin, which scrolls
        // the flipped document to its end.
        let frame = NSRect(x: 0, y: 0, width: width, height: max(contentSize.height, ceil(used + 2 * textView.textContainerInset.height)))
        if textView.frame != frame { textView.frame = frame }
    }

    private func scheduleStep() {
        guard !stepScheduled, laidOutCharacters < textLength else { return }
        stepScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.stepScheduled = false
            self.layOutNextStep()
            self.fitSize()
            self.scheduleStep()
        }
    }

    public override func layout() {
        super.layout()
        defer {
            if !scrolledToTop {
                scrolledToTop = true
                contentView.scroll(to: .zero)
                reflectScrolledClipView(contentView)
            }
        }
        let width = contentSize.width
        var inset = horizontalInset
        if let readingWidth, width > readingWidth + 2 * horizontalInset { inset = floor((width - readingWidth) / 2) }
        if textView.textContainerInset.width != inset { textView.textContainerInset = NSSize(width: inset, height: 14) }
        let textWidth = wraps ? width - 2 * inset : Self.unwrappedWidth
        if laidOutWidth != textWidth {
            laidOutWidth = textWidth
            laidOutCharacters = 0
            textView.frame = NSRect(x: 0, y: 0, width: width, height: max(contentSize.height, textView.frame.height))
        }
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            repeat { layOutNextStep() } while laidOutCharacters < textLength && lm.usedRect(for: tc).height < 1.5 * contentSize.height
        }
        fitSize()
        scheduleStep()
    }
}

/// Main content plus a side panel; side by side when wide, stacked when narrow (Finder's
/// preview column). `sideLeading` puts the panel on the left (documents) or right (images).
public final class TwoPaneView: NSView {
    public let main: NSView
    public let side: NSView
    public let sideWidth: CGFloat
    public let sideLeading: Bool
    private let separator = NSBox()

    public init(main: NSView, side: NSView, sideWidth: CGFloat = 280, sideLeading: Bool = false) {
        self.main = main; self.side = side; self.sideWidth = sideWidth; self.sideLeading = sideLeading
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        separator.boxType = .separator
        addSubview(main); addSubview(side); addSubview(separator)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    public var isStacked: Bool { bounds.width < 640 }

    public override func layout() {
        super.layout()
        let b = bounds
        if !isStacked {
            let sw = min(sideWidth, floor(b.width * 0.45))
            if sideLeading {
                side.frame = NSRect(x: 0, y: 0, width: sw, height: b.height)
                separator.frame = NSRect(x: sw, y: 0, width: 1, height: b.height)
                main.frame = NSRect(x: sw + 1, y: 0, width: b.width - sw - 1, height: b.height)
            } else {
                main.frame = NSRect(x: 0, y: 0, width: b.width - sw - 1, height: b.height)
                separator.frame = NSRect(x: b.width - sw - 1, y: 0, width: 1, height: b.height)
                side.frame = NSRect(x: b.width - sw, y: 0, width: sw, height: b.height)
            }
        } else {
            let sh = floor(b.height * (sideLeading ? 0.38 : 0.42))
            if sideLeading { // side on top
                side.frame = NSRect(x: 0, y: b.height - sh, width: b.width, height: sh)
                separator.frame = NSRect(x: 0, y: b.height - sh - 1, width: b.width, height: 1)
                main.frame = NSRect(x: 0, y: 0, width: b.width, height: b.height - sh - 1)
            } else { // side below
                main.frame = NSRect(x: 0, y: sh + 1, width: b.width, height: b.height - sh - 1)
                separator.frame = NSRect(x: 0, y: sh, width: b.width, height: 1)
                side.frame = NSRect(x: 0, y: 0, width: b.width, height: sh)
            }
        }
        main.needsLayout = true
        side.needsLayout = true
    }
}

/// Side-panel text: title, kind, facts, sections (outlines/layers), notices.
public enum InfoText {
    public struct Item: Equatable {
        public var text: String
        public var depth: Int
        public var dimmed: Bool
        public var detail: String?
        public init(_ text: String, depth: Int = 0, dimmed: Bool = false, detail: String? = nil) {
            self.text = InfoText.clip(text, 300); self.depth = depth; self.dimmed = dimmed; self.detail = detail.map { InfoText.clip($0, 200) }
        }
    }

    public struct Section: Equatable {
        public var title: String
        public var items: [Item]
        public var more: Int
        public init(title: String, items: [Item], more: Int = 0) { self.title = title; self.items = items; self.more = more }
    }

    /// Names and values come from the file and can be megabytes long; the panel needs one line.
    static func clip(_ s: String, _ n: Int) -> String {
        if s.utf8.count <= n { return s }
        let p = s.prefix(n)
        return p.endIndex == s.endIndex ? s : p + "…"
    }
    private static let maxTitle = 300, maxFact = 600

    public static func build(title: String, kind: String, facts: [(String, String)], sections: [Section], notices: [String],
                             leadImage: CGImage? = nil, leadImageMaxWidth: CGFloat = 240) -> NSAttributedString {
        let s = NSMutableAttributedString()
        if let leadImage { s.append(DocRenderer.imageString(leadImage, maxWidth: leadImageMaxWidth, maxHeight: leadImageMaxWidth * 1.5, center: true)) }
        let tp = NSMutableParagraphStyle(); tp.paragraphSpacing = 2
        s.append(NSAttributedString(string: clip(title, maxTitle) + "\n", attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: tp]))
        let kp = NSMutableParagraphStyle(); kp.paragraphSpacing = 10
        s.append(NSAttributedString(string: kind + "\n", attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: kp]))
        if !facts.isEmpty {
            let words = NSMutableParagraphStyle()
            words.tabStops = [NSTextTab(textAlignment: .left, location: 96)]
            words.headIndent = 96
            words.paragraphSpacing = 3
            let characters = words.mutableCopy() as! NSMutableParagraphStyle
            characters.lineBreakMode = .byCharWrapping
            for (k, long) in facts {
                let v = clip(long, maxFact)
                // Long identifiers have no break point and would drop below their label.
                let fp = v.split(separator: " ").contains { $0.count > 24 } ? characters : words
                s.append(NSAttributedString(string: k + "\t", attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: fp]))
                s.append(NSAttributedString(string: v + "\n", attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.labelColor, .paragraphStyle: fp]))
            }
        }
        for n in notices {
            let np = NSMutableParagraphStyle(); np.paragraphSpacingBefore = 8; np.paragraphSpacing = 4
            s.append(NSAttributedString(string: n + "\n", attributes: [.font: NSFont.systemFont(ofSize: 11.5).withTraits(.italic), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: np]))
        }
        for sec in sections where !sec.items.isEmpty {
            let hp = NSMutableParagraphStyle(); hp.paragraphSpacingBefore = 12; hp.paragraphSpacing = 4
            s.append(NSAttributedString(string: sec.title.uppercased(with: L10n.locale) + "\n", attributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: hp]))
            for it in sec.items {
                let ip = NSMutableParagraphStyle()
                let indent = CGFloat(max(0, min(it.depth, 10))) * 14
                ip.firstLineHeadIndent = indent
                ip.headIndent = indent + 10
                ip.paragraphSpacing = 2
                ip.lineBreakMode = .byWordWrapping
                s.append(NSAttributedString(string: it.text, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: it.dimmed ? NSColor.tertiaryLabelColor : NSColor.labelColor, .paragraphStyle: ip]))
                if let d = it.detail {
                    s.append(NSAttributedString(string: "  " + d, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: ip]))
                }
                s.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: ip]))
            }
            if sec.more > 0 {
                s.append(NSAttributedString(string: L10n.f("%d more", sec.more) + "\n", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.tertiaryLabelColor]))
            }
        }
        return s
    }

    /// Plain-text form for golden tests.
    public static func plain(title: String, kind: String, facts: [(String, String)], sections: [Section], notices: [String]) -> String {
        var out = [clip(title, maxTitle), kind]
        for (k, v) in facts { out.append("\(k): \(clip(v, maxFact))") }
        for n in notices { out.append("! \(n)") }
        for sec in sections where !sec.items.isEmpty {
            out.append("[\(sec.title)]")
            for it in sec.items {
                out.append(DocBlocks.indent(it.depth) + it.text + (it.dimmed ? " (hidden)" : "") + (it.detail.map { " — \($0)" } ?? ""))
            }
            if sec.more > 0 { out.append("(+\(sec.more))") }
        }
        return out.joined(separator: "\n")
    }
}
