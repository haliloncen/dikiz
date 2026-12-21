import AppKit

/// A simple information card in the middle of the preview: symbol, title, subtitle and key/value rows.
/// Used by stubs ("Dikiz · Family · file · UTI"), messages (secret, damaged or unsupported file) and
/// real cards (pkg summary, STEP, ...). It is content: no background of its own.
public final class CardView: NSView {
    public struct Row: Sendable { public let key: String; public let value: String
        public init(_ key: String, _ value: String) { self.key = key; self.value = value } }

    /// What the card says; messages get a symbol above the title.
    public enum Kind: Sendable {
        case info
        /// A type or content Dikiz does not show.
        case unsupported
        /// The file is damaged or could not be read.
        case error
        /// A secret that is not shown.
        case withheld

        var symbol: String? {
            switch self {
            case .info: return nil
            case .unsupported: return "doc.questionmark"
            case .error: return "exclamationmark.triangle"
            case .withheld: return "lock.doc"
            }
        }
    }

    /// What the card says (tests, callers that style around it).
    public let kind: Kind
    private let symbolView = NSImageView()
    private let titleField: NSTextField
    private let subtitleField: NSTextField?
    private let rowFields: [(key: NSTextField, value: NSTextField)]
    private let keyWidth: CGFloat

    public init(title: String, subtitle: String? = nil, rows: [Row] = [], kind: Kind = .info) {
        titleField = NSTextField(wrappingLabelWithString: title)
        subtitleField = subtitle.map { NSTextField(wrappingLabelWithString: $0) }
        rowFields = rows.map { (NSTextField(labelWithString: $0.key), NSTextField(wrappingLabelWithString: $0.value)) }
        keyWidth = min(Self.maxKeyWidth, rows.map { ceil(($0.key as NSString).size(withAttributes: [.font: DikizStyle.Font.cardKey]).width) + 4 }.max() ?? 0)
        self.kind = kind
        super.init(frame: NSRect(x: 0, y: 0, width: 520, height: 320))
        if let name = kind.symbol {
            symbolView.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(DikizStyle.Font.cardSymbol)
            symbolView.contentTintColor = DikizStyle.textSecondary
            symbolView.setAccessibilityElement(false) // the title says it
            addSubview(symbolView)
        }
        titleField.font = DikizStyle.Font.cardTitle
        titleField.maximumNumberOfLines = 3
        subtitleField?.font = DikizStyle.Font.body
        subtitleField?.textColor = DikizStyle.textSecondary
        subtitleField?.maximumNumberOfLines = 6
        for field in [titleField, subtitleField].compactMap({ $0 }) {
            field.alignment = .center
            field.isSelectable = false
            field.lineBreakMode = .byWordWrapping
            field.cell?.truncatesLastVisibleLine = true
            addSubview(field)
        }
        for (key, value) in rowFields {
            key.font = DikizStyle.Font.cardKey
            key.textColor = DikizStyle.textSecondary
            key.alignment = .right
            key.lineBreakMode = .byTruncatingTail
            value.font = DikizStyle.Font.cardValue
            value.maximumNumberOfLines = 3
            value.cell?.truncatesLastVisibleLine = true
            value.isSelectable = true
            addSubview(key)
            addSubview(value)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    private static let maxKeyWidth: CGFloat = 170
    private static let columnGap: CGFloat = 12

    public override var isFlipped: Bool { true }
    public override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsLayout = true }

    /// Centred block, at most 420 wide, 24 from the edges. A card taller than the view starts at the top.
    public override func layout() {
        super.layout()
        let inset = DikizStyle.Spacing.card
        let width = max(40, min(DikizStyle.Size.cardMaxWidth, bounds.width - 2 * inset))
        func height(_ field: NSTextField, _ w: CGFloat) -> CGFloat {
            ceil(field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: w, height: 10_000)).height ?? 16)
        }
        var blocks: [(height: CGFloat, gapAfter: CGFloat, place: (CGFloat) -> Void)] = []
        let left = ((bounds.width - width) / 2).rounded()

        if let image = symbolView.image {
            let s = image.size
            blocks.append((ceil(s.height), 10, { [self] y in
                symbolView.frame = NSRect(x: bounds.midX - s.width / 2, y: y, width: s.width, height: ceil(s.height))
            }))
        }
        for (field, gap) in [(titleField, CGFloat(4)), (subtitleField, 0)] {
            guard let field else { continue }
            let h = height(field, width)
            blocks.append((h, gap, { y in field.frame = NSRect(x: left, y: y, width: width, height: h) }))
        }
        if !rowFields.isEmpty {
            blocks[blocks.count - 1].gapAfter = 16
            // The grid is as wide as its content, so short rows sit under the title, not at the left edge.
            let valueRoom = max(40, width - keyWidth - Self.columnGap)
            let valueWidth = min(valueRoom, rowFields.map { ceil($0.value.cell?.cellSize.width ?? valueRoom) }.max() ?? valueRoom)
            let gridLeft = ((bounds.width - keyWidth - Self.columnGap - valueWidth) / 2).rounded()
            for (key, value) in rowFields {
                let h = height(value, valueWidth), keyHeight = height(key, keyWidth)
                blocks.append((h, 5, { [self] y in
                    key.frame = NSRect(x: gridLeft, y: y + 1, width: keyWidth, height: keyHeight)
                    value.frame = NSRect(x: gridLeft + keyWidth + Self.columnGap, y: y, width: valueWidth, height: h)
                }))
            }
        }
        let total = blocks.dropLast().reduce(0) { $0 + $1.height + $1.gapAfter } + (blocks.last?.height ?? 0)
        var y = max(inset, ((bounds.height - total) / 2).rounded())
        for block in blocks {
            block.place(y)
            y += block.height + block.gapAfter
        }
    }

    /// Every stub preview shows exactly this card: "Dikiz · <Family> · <file name> · <UTI>".
    public static func stub(family: String, fileName: String, uti: String, extra: [Row] = []) -> CardView {
        // l10n-scan: off (the app name)
        CardView(title: "Dikiz · \(family)", subtitle: "\(fileName) · \(uti)", rows: extra)
        // l10n-scan: on
    }
}
