import AppKit
import Core
import RenderKit
import SecretSniff

enum EXRRender {
    /// Preview decode size (long side) and time cap; the thumbnail uses its own pixel size.
    static let previewSide = 2048
    static let previewSeconds = 3.0
    static let thumbnailSeconds = 1.5

    /// First displayable (part, layer).
    static func defaultSelection(_ file: EXRFile) -> (Int, EXRFile.Layer)? {
        for p in file.parts where !p.isDeep {
            if let l = p.layers.first { return (p.index, l) }
        }
        return nil
    }

    /// Exposure for a still: 0, unless the picture is far too bright or too dark.
    static func stillExposure(_ img: EXRFile.FloatImage) -> Float {
        let auto = EXRToneMap.autoExposure(img)
        return (auto < -1 || auto > 3) ? auto : 0
    }

    static func thumbnail(input: ThumbnailInput) throws -> ThumbnailDrawing? {
        let file = try EXRFile(url: input.url)
        guard let (part, layer) = defaultSelection(file) else { return nil }
        let side = Int(max(input.maximumSize.width, input.maximumSize.height) * max(1, input.scale))
        let img = try file.decode(part: part, layer: layer, maxSide: max(32, side), seconds: thumbnailSeconds)
        guard let cg = EXRToneMap.image(img, exposure: stillExposure(img)) else { return nil }
        return ThumbDraw.image(cg, maximumSize: input.maximumSize, badge: "EXR")
    }

    @MainActor
    static func makeView(url: URL) throws -> NSView {
        let file = try EXRFile(url: url)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        Retain.attach(EXRViewController(file: file, url: url, in: root), to: root)
        return root
    }
}

/// EXR preview: the image, a header with the facts and a floating cluster with the layer pull-down and
/// the exposure slider.
/// The root view owns the controller (`Retain`), so the controller must not hold the root: the pair
/// would keep the open file and up to 86 MB of pixels for the life of the extension process.
@MainActor
final class EXRViewController: NSObject {
    let file: EXRFile
    private let canvas = ImageCanvasView(image: nil)
    private let header = PreviewHeader(density: .compact)
    private var layers: ClusterPullDown?
    private let exposure = ClusterSlider(value: 0, in: -8...8, label: L10n.t("Exposure"), preferredWidth: 180)
    private let exposureLabel = ClusterLabel("", reserving: "+8.0 EV", style: .value)
    /// The picker stays usable (and fast) with at most this many entries.
    private static let maxChoices = 500
    private var choices: [(part: Int, layer: EXRFile.Layer)] = []
    private var current: EXRFile.FloatImage?

    init(file: EXRFile, url: URL, in root: NSView) {
        self.file = file
        super.init()
        for p in file.parts where !p.isDeep && choices.count < EXRViewController.maxChoices {
            for l in p.layers { choices.append((p.index, l)) }
        }
        build(in: root)
        if !choices.isEmpty { select(0) } else { showFacts(message: L10n.t("No displayable channels (deep or empty data).")) }
    }

    private func build(in view: NSView) {
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.allowUpscale = false
        canvas.keepsClearOfCluster = true
        header.translatesAutoresizingMaskIntoConstraints = false
        var items: [FloatingCluster.Item] = []
        if choices.count > 1 {
            let names = choices.map { c -> String in
                let p = file.parts[c.part]
                let prefix = file.parts.count > 1 ? "\(p.name ?? "part \(c.part)") · " : ""
                // Part and layer names are file text in the cluster's pull-down: masked like the header facts.
                return TextMasking.label(prefix + c.layer.label)
            }
            let pull = ClusterPullDown(items: names, label: L10n.t("Layer"), onSelect: { [weak self] i in self?.select(i) })
            layers = pull
            items += [.secondary(pull), .separator]
        }
        exposure.valueDescription = { String(format: "%+.1f EV", $0) }
        exposure.onChange = { [weak self] _ in self?.render() }
        // The reading in secondary text, then a separator and the action as a symbol button: the action
        // must not pass for a second reading. The sun says what the slider is for.
        let auto = ClusterButton(symbol: "wand.and.stars", label: L10n.t("Automatic exposure")) { [weak self] in
            self?.autoExposure()
        }
        items += [.secondary(ClusterGlyph(symbol: "sun.max", label: L10n.t("Exposure"))), .primary(exposure),
                  .secondary(exposureLabel), .separator, .secondary(auto)]
        view.addSubview(header)
        view.addSubview(canvas)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            canvas.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            canvas.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            canvas.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let cluster = FloatingCluster(label: L10n.t("Image controls"), items: items)
        cluster.install(over: canvas)
        cluster.onPresentationChange = { [weak canvas] _ in canvas?.needsDisplay = true }
    }

    private func select(_ i: Int) {
        let c = choices[i]
        layers?.selection = i
        do {
            let img = try file.decode(part: c.part, layer: c.layer, maxSide: EXRRender.previewSide, seconds: EXRRender.previewSeconds)
            current = img
            exposure.value = Double(EXRRender.stillExposure(img))
            render()
            showFacts(message: img.timedOut ? L10n.t("partial: time limit reached")
                : img.chunksFailed > 0 ? L10n.n(Int(img.chunksFailed), "%d damaged blocks") : nil)
        } catch {
            current = nil
            canvas.image = nil
            showFacts(message: String(describing: error))
        }
    }

    private func render() {
        guard let img = current else { return }
        let ev = Float(exposure.value)
        canvas.image = EXRToneMap.image(img, exposure: ev)
        exposureLabel.stringValue = String(format: "%+.1f EV", ev)
    }

    private func showFacts(message: String?) {
        let sel = choices.isEmpty ? 0 : choices[max(0, layers?.selection ?? 0)].part
        let p = file.parts[min(sel, file.parts.count - 1)]
        var parts = ["OpenEXR", "\(p.dataWindow.width) × \(p.dataWindow.height)", p.compression, p.storage]
        if file.parts.count > 1 { parts.append(L10n.n(Int(file.parts.count), "%d parts")) }
        let layerCount = file.parts.reduce(0) { $0 + $1.layers.count }
        if layerCount > 1 { parts.append(L10n.n(Int(layerCount), "%d layers")) }
        parts.append(L10n.n(Int(p.channels.count), "%d channels"))
        if p.displayWindow.width != p.dataWindow.width || p.displayWindow.height != p.dataWindow.height {
            parts.append(L10n.t("display") + " \(p.displayWindow.width) × \(p.displayWindow.height)")
        }
        parts += Self.attributeFacts(p.attributes)
        if let message { parts.append(message) }
        header.facts = parts.joined(separator: "  ·  ")
        header.factsField.toolTip = TextMasking.label(p.channels.map(\.name).joined(separator: ", "))
    }

    /// The header's attribute facts ("owner: …", "comments: …"): file text, so it goes through the
    /// same masking as every text viewer (a token or a URL password in a comment stays hidden).
    nonisolated static func attributeFacts(_ attributes: [(String, String)]) -> [String] {
        attributes.prefix(3).filter { ["software", "owner", "comments", "capDate"].contains($0.0) }
            .map { TextMasking.label("\($0.0): \($0.1)") }
    }

    private func autoExposure() {
        guard let img = current else { return }
        exposure.value = Double(EXRToneMap.autoExposure(img))
        render()
    }
}
