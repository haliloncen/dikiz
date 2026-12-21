import AppKit
import RenderKit

/// Renders an `Inspection` as one scrolling rich-text document: header (icon, title, subtitle),
/// optional large image, then sections with key/value rows, lists and monospaced text.
/// Plain NSTextView (no WebKit): fast, selectable, follows the system appearance.
final class ReportView: NSScrollView {
    let textView: NSTextView

    init(_ inspection: Inspection, frame: NSRect = NSRect(x: 0, y: 0, width: 800, height: 600)) {
        // TextKit 1: attachments render reliably when the view is drawn offscreen.
        let tv = NSTextView(usingTextLayoutManager: false)
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = true
        tv.backgroundColor = .textBackgroundColor
        tv.textContainerInset = NSSize(width: 22, height: 20)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        self.textView = tv
        super.init(frame: frame)
        hasVerticalScroller = true
        autohidesScrollers = true
        borderType = .noBorder
        drawsBackground = true
        documentView = tv
        tv.frame = NSRect(origin: .zero, size: frame.size)
        tv.textStorage?.setAttributedString(ReportView.attributed(inspection))
    }

    /// Resizing while at the top must stay at the top (a shrinking clip view can otherwise leave
    /// the title half hidden).
    override func setFrameSize(_ newSize: NSSize) {
        let atTop = contentView.bounds.origin.y <= 0.5
        super.setFrameSize(newSize)
        if atTop { scrollToTop() }
    }

    private func scrollToTop() {
        contentView.scroll(to: NSPoint(x: 0, y: 0))
        reflectScrolledClipView(contentView)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    static func attributed(_ i: Inspection) -> NSAttributedString {
        let r = i.report
        let out = NSMutableAttributedString()
        let body = NSFont.systemFont(ofSize: 12)
        let mono = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        func para(_ f: (NSMutableParagraphStyle) -> Void) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle(); p.lineBreakMode = .byWordWrapping; f(p); return p
        }
        // Header: icon + title on one line.
        let titleStyle = para { $0.paragraphSpacing = 2; $0.lineHeightMultiple = 1.05 }
        if let icon = i.icon {
            let side: CGFloat = 56
            out.append(attachment(icon, size: CGSize(width: side, height: side * CGFloat(icon.height) / CGFloat(max(1, icon.width))), baselineOffset: -16))
            out.append(NSAttributedString(string: "  ", attributes: [.font: NSFont.systemFont(ofSize: 22)]))
        }
        out.append(NSAttributedString(string: r.title + "\n", attributes: [.font: NSFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: titleStyle]))
        let sub = r.kind + (r.subtitle.map { " · \($0)" } ?? "")
        out.append(NSAttributedString(string: sub + "\n", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor,
                                                                       .paragraphStyle: para { $0.paragraphSpacing = 8 }]))
        for w in r.warnings {
            out.append(NSAttributedString(string: "⚠︎ \(w)\n", attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.systemOrange,
                                                                             .paragraphStyle: para { $0.paragraphSpacing = 4 }]))
        }
        for n in r.notes {
            out.append(NSAttributedString(string: "\(n)\n", attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor,
                                                                          .paragraphStyle: para { $0.paragraphSpacing = 4 }]))
        }
        if let hero = i.hero {
            let maxW: CGFloat = 420, maxH: CGFloat = 360
            let scale = min(1, maxW / CGFloat(hero.width), maxH / CGFloat(hero.height))
            let size = CGSize(width: CGFloat(hero.width) * scale, height: CGFloat(hero.height) * scale)
            out.append(attachment(hero, size: size, baselineOffset: 0))
            out.append(NSAttributedString(string: "\n", attributes: [.font: body, .paragraphStyle: para { $0.paragraphSpacing = 6 }]))
        }
        let keyStyle = para { $0.tabStops = [NSTextTab(textAlignment: .left, location: 190)]; $0.headIndent = 190; $0.paragraphSpacing = 2 }
        let itemStyle = para { $0.headIndent = 12; $0.paragraphSpacing = 1 }
        let textStyle = para { $0.firstLineHeadIndent = 8; $0.headIndent = 8; $0.paragraphSpacing = 0 }
        for s in r.sections {
            out.append(NSAttributedString(string: s.title + "\n", attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.labelColor,
                                                                               .paragraphStyle: para { $0.paragraphSpacingBefore = 14; $0.paragraphSpacing = 4 }]))
            for row in s.rows {
                let line = NSMutableAttributedString(string: row.key + "\t", attributes: [.font: body, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: keyStyle])
                line.append(NSAttributedString(string: row.value + "\n", attributes: [.font: mono, .foregroundColor: NSColor.labelColor, .paragraphStyle: keyStyle]))
                out.append(line)
            }
            if !s.items.isEmpty {
                let joined = s.items.joined(separator: "\n") + "\n"
                out.append(NSAttributedString(string: joined, attributes: [.font: mono, .foregroundColor: NSColor.labelColor, .paragraphStyle: itemStyle]))
            }
            if s.moreItems > 0 {
                out.append(NSAttributedString(string: Loc.more(s.moreItems) + "\n", attributes: [.font: body, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: itemStyle]))
            }
            if let t = s.text {
                let block = t.hasSuffix("\n") ? t : t + "\n"
                out.append(NSAttributedString(string: block, attributes: [.font: mono, .foregroundColor: NSColor.labelColor, .backgroundColor: NSColor.quaternarySystemFill, .paragraphStyle: textStyle]))
            }
        }
        return out
    }

    static func attachment(_ image: CGImage, size: CGSize, baselineOffset: CGFloat) -> NSAttributedString {
        let a = NSTextAttachment()
        a.image = NSImage(cgImage: image, size: size)
        a.bounds = CGRect(x: 0, y: baselineOffset, width: size.width, height: size.height)
        return NSAttributedString(attachment: a)
    }
}
