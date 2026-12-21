import AppKit
import Metal
import RenderKit
import SceneKit
import simd

/// 3D model area. First content is a still image (works without interaction, in offscreen rendering
/// and without GPU memory); the first click, drag, scroll or pinch swaps in a live SCNView and
/// orbits the camera (interaction in the Space panel is unverified, so it is a bonus).
final class ModelCanvas: NSView {
    private(set) var model: Model3D
    var plate: Int? { didSet { if plate != oldValue { reset() } } }
    private var camera: OrbitCamera?
    private var homeCamera: OrbitCamera?
    private let imageView = NSImageView()
    private var scnView: SCNView?
    private var cameraNode: SCNNode?
    private var reach: SceneBuilder.Reach?
    private var generation = 0
    private var renderedSize = CGSize.zero
    private var renderedDark: Bool?
    private var pendingRender: DispatchWorkItem?
    private let hint = NSTextField(labelWithString: L10n.t("Click and drag to rotate"))
    private var partialNote: NSTextField?
    var onInteraction: (() -> Void)?
    /// Height a floating cluster keeps at the bottom: the fitted model stays above it.
    var bottomInset: CGFloat = 0 { didSet { if bottomInset != oldValue { camera = nil; homeCamera = nil; needsLayout = true } } }
    /// Narrower than this, the hint is left out (Finder's column, Spotlight): it would crowd the model.
    static let hintMinimumWidth: CGFloat = 420
    private var renderedInset: CGFloat = 0

    init(model: Model3D, plate: Int?) {
        self.model = model
        self.plate = plate
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
        imageView.imageScaling = .scaleAxesIndependently
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
        // Top left, away from the cluster's band at the bottom; secondary, not tertiary, so it can be read.
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        addSubview(hint)
        if let reason = model.partialReason { // an incomplete model must not look complete
            let b = NSTextField(labelWithString: reason.note)
            b.font = .systemFont(ofSize: 12, weight: .medium)
            b.textColor = .systemOrange
            addSubview(b)
            partialNote = b
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    /// True once the live SCNView has replaced the snapshot.
    var isInteractive: Bool { scnView != nil }
    /// The "Click and drag to rotate" line (tests check where it sits).
    var hintFrame: NSRect? { hint.isHidden ? nil : hint.frame }
    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        imageView.frame = bounds
        scnView?.frame = bounds
        let hs = hint.fittingSize
        hint.isHidden = scnView != nil || bounds.width < Self.hintMinimumWidth
        // Too narrow for the line: the same words as the tooltip, until the model is live.
        let tip = scnView == nil && hint.isHidden ? hint.stringValue : nil
        if toolTip != tip { toolTip = tip }
        hint.frame = NSRect(x: 12, y: bounds.height - 12 - hs.height, width: min(hs.width, max(0, bounds.width - 24)), height: hs.height)
        if let p = partialNote {
            let s = p.fittingSize, top = hint.isHidden ? bounds.height - 12 : hint.frame.minY - 4
            p.frame = NSRect(x: 12, y: top - s.height, width: min(s.width, bounds.width - 24), height: s.height)
        }
        guard scnView == nil, bounds.width >= 8, bounds.height >= 8 else { return }
        if imageView.image == nil || renderedDark != isDark || renderedInset != bottomInset {
            render(inBackground: false)
        } else if abs(renderedSize.width - bounds.width) > 2 || abs(renderedSize.height - bounds.height) > 2 {
            imageView.frame = bounds
            pendingRender?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.render(inBackground: true) }
            pendingRender = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
        if let scn = scnView { scn.scene?.background.contents = backgroundColour() }
    }

    func backgroundColour() -> NSColor { isDark ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.975, alpha: 1) }

    /// Fitted into the part of a picture of `size` above `bottomInset`.
    func currentCamera(size: CGSize) -> OrbitCamera {
        if let c = camera { return c }
        let free = max(1, size.height - bottomInset)
        var c = OrbitCamera.fitting(model: model, plate: plate, aspect: size.width / free)
        if bottomInset > 0 { c = c.raised(clearing: bottomInset, of: size.height) }
        camera = c
        homeCamera = c
        return c
    }

    /// The first image comes with the first layout (milliseconds); later
    /// ones replace it when they are ready.
    private func render(inBackground: Bool) {
        let scale = window?.backingScaleFactor ?? 2
        let size = bounds.size
        guard scnView == nil, size.width >= 8, size.height >= 8 else { return }
        camera = nil // nobody has moved it yet: fit it to the new shape
        var req = RenderRequest(model: model, plate: plate, camera: currentCamera(size: size),
                                pixelSize: CGSize(width: size.width * scale, height: size.height * scale))
        req.fullBed = true
        req.dark = isDark
        req.transparent = true
        renderedSize = size
        renderedDark = isDark
        renderedInset = bottomInset
        generation += 1
        let current = generation
        func show(_ image: CGImage?) {
            if let image, current == generation { imageView.image = NSImage(cgImage: image, size: size) }
        }
        guard inBackground else { return show(SoftwareRenderer().render(req)) }
        DispatchQueue.global(qos: .userInitiated).async {
            let image = SoftwareRenderer().render(req)
            DispatchQueue.main.async { show(image) }
        }
    }

    func reset() {
        camera = nil
        if let scn = scnView {
            scn.removeFromSuperview()
            scnView = nil
            cameraNode = nil
        }
        imageView.isHidden = false
        imageView.image = nil
        needsLayout = true
    }

    override func draw(_ dirtyRect: NSRect) {
        backgroundColour().setFill()
        bounds.fill()
    }

    // MARK: - Interaction

    private func activate() {
        guard scnView == nil, bounds.width >= 8, let device = MTLCreateSystemDefaultDevice() else { return }
        var req = RenderRequest(model: model, plate: plate, camera: currentCamera(size: bounds.size), pixelSize: bounds.size)
        req.fullBed = true
        req.dark = isDark
        req.transparent = false
        let bg = backgroundColour().usingColorSpace(.sRGB) ?? .white
        req.background = RGBA(Float(bg.redComponent), Float(bg.greenComponent), Float(bg.blueComponent))
        guard let (scene, cam) = SceneBuilder.scene(req, device: device) else { return }
        let view = SCNView(frame: bounds, options: [SCNView.Option.preferredDevice.rawValue: device])
        view.scene = scene
        view.pointOfView = cam
        view.allowsCameraControl = false
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = false
        view.autoresizingMask = [.width, .height]
        addSubview(view, positioned: .below, relativeTo: hint)
        scnView = view
        cameraNode = cam
        reach = SceneBuilder.Reach(req)
        imageView.isHidden = true
        hint.isHidden = true
        onInteraction?()
    }

    private func update(_ change: (inout OrbitCamera) -> Void) {
        activate()
        guard var c = camera, let node = cameraNode, let reach else { return }
        change(&c)
        c.elevation = min(max(c.elevation, -1.5), 1.5)
        c.distance = min(max(c.distance, 1e-3), (homeCamera?.distance ?? c.distance) * 20)
        camera = c
        SceneBuilder.apply(c, to: node, reach: reach)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let home = homeCamera { update { $0 = home }; return }
        activate()
    }

    override func mouseDragged(with event: NSEvent) {
        update { c in
            c.azimuth -= Float(event.deltaX) * 0.01
            c.elevation += Float(event.deltaY) * 0.01
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let dy = Float(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)
        update { c in c.distance *= exp(-dy) }
    }

    override func magnify(with event: NSEvent) {
        update { c in c.distance /= Float(max(0.2, 1 + event.magnification)) }
    }

    override func rotate(with event: NSEvent) {
        update { c in c.azimuth += Float(event.rotation) * .pi / 180 }
    }
}

/// The 3D canvas with the plate picker (Bambu/Orca projects with several plates) floating at its bottom.
final class ModelPreviewContent: NSView {
    let canvas: ModelCanvas
    private(set) var plates: ClusterPullDown?
    private var cluster: FloatingCluster?
    var onPlateChange: ((Int?) -> Void)?

    init(model: Model3D, plate: Int?) {
        canvas = ModelCanvas(model: model, plate: plate)
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
        addSubview(canvas)
        if model.plateCount > 1 {
            let count = model.plateCount
            var names = [L10n.t("All plates")]
            for i in 1...count {
                let name = i - 1 < model.plateNames.count ? model.plateNames[i - 1] : ""
                names.append(name.isEmpty ? "\(L10n.t("Plate")) \(i)" : "\(L10n.t("Plate")) \(i): \(name)")
            }
            let p = ClusterPullDown(items: names, selection: plate ?? 0, label: L10n.t("Plate"), title: { i in
                i == 0 ? L10n.t("All plates") : String(format: L10n.t("Plate %d of %d"), i, count)
            }) { [weak self] i in self?.choose(plate: i) }
            p.compactTitleForSelection = { i in i == 0 ? L10n.t("All plates") : "\(i) / \(count)" }
            let c = FloatingCluster(label: L10n.t("Plate controls"), items: [.primary(p)])
            c.install(over: canvas)
            c.onPresentationChange = { [weak self] _ in self?.needsLayout = true }
            plates = p
            cluster = c
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    private func choose(plate i: Int) {
        canvas.plate = i == 0 ? nil : i
        onPlateChange?(canvas.plate)
    }

    override func layout() {
        super.layout()
        canvas.frame = bounds
        canvas.bottomInset = cluster == nil ? 0 : FloatingCluster.canvasInset(for: bounds.size)
    }
}

/// Shows one image centred (embedded previews, toolpath renders) over the window background.
final class ImageCanvas: NSView {
    let imageView = NSImageView()
    private let placeholder: NSTextField?
    /// Room around the image; the bottom grows under a floating cluster.
    var fitInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16) { didSet { needsLayout = true } }

    init(image: CGImage?, placeholder: String? = nil, caption: String? = nil) {
        if image == nil, let p = placeholder {
            let f = NSTextField(labelWithString: p)
            f.font = .systemFont(ofSize: 48, weight: .bold)
            f.textColor = .tertiaryLabelColor
            f.alignment = .center
            self.placeholder = f
        } else {
            self.placeholder = nil
        }
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
        if let image { imageView.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)) }
        imageView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(imageView)
        if let p = self.placeholder { addSubview(p) }
        if let caption {
            let c = NSTextField(labelWithString: caption)
            c.font = .systemFont(ofSize: 11)
            c.textColor = .tertiaryLabelColor
            c.tag = 77
            addSubview(c)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    func setImage(_ image: CGImage?) {
        imageView.image = image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }

    /// Where the image is fitted.
    var fitRect: NSRect {
        NSRect(x: fitInsets.left, y: fitInsets.bottom, width: max(0, bounds.width - fitInsets.left - fitInsets.right),
               height: max(0, bounds.height - fitInsets.top - fitInsets.bottom))
    }

    override func layout() {
        super.layout()
        imageView.frame = fitRect
        if let p = placeholder {
            let s = p.fittingSize
            p.frame = NSRect(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2, width: s.width, height: s.height)
        }
        if let c = viewWithTag(77) {
            let s = c.fittingSize
            c.frame = NSRect(x: 12, y: 8, width: s.width, height: s.height)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
    }
}

/// G-code toolpath with the layer slider floating at its bottom.
final class ToolpathCanvas: NSView {
    private let toolpath: Toolpath
    private let filament: RGBA?
    private let image = ImageCanvas(image: nil)
    /// "Layer 42 / 180 · Z 8.4 mm" on the cluster; a caption when there is nothing to slide.
    private let label: NSTextField
    private let slider: ClusterSlider?
    private let cluster: FloatingCluster?
    /// What the newest request asks for, and whether a render is under way. One runs at a time; a
    /// moving slider only replaces the next request, it never piles up work.
    private struct Request: Equatable { var layers: Int; var size: CGSize; var scale: CGFloat }
    private var wanted: Request?
    private var busy = false

    /// `firstImage` was drawn while loading; a render in the size of the view replaces it.
    init(toolpath: Toolpath, filament: RGBA?, firstImage: CGImage?) {
        self.toolpath = toolpath
        self.filament = filament
        let n = toolpath.layerCount
        if n >= 2 {
            let count = ClusterLabel("", reserving: ToolpathCanvas.text(layer: n, of: toolpath))
            let layers = ClusterSlider(value: Double(n), in: 1...Double(n), label: L10n.t("Layer"))
            label = count
            slider = layers
            cluster = FloatingCluster(label: L10n.t("Layer controls"), items: [.secondary(count), .primary(layers)])
        } else {
            label = NSTextField(labelWithString: "")
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabelColor
            slider = nil
            cluster = nil
        }
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
        image.setImage(firstImage)
        addSubview(image)
        if let slider, let cluster {
            slider.valueDescription = { String(format: L10n.t("Layer %d of %d"), Int($0.rounded()), n) }
            slider.onChange = { [weak self] _ in self?.sliderMoved() }
            cluster.install(in: self)
            cluster.onPresentationChange = { [weak self] _ in self?.needsLayout = true }
        } else {
            addSubview(label)
        }
        updateLabel()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    var layerLimit: Int { slider.map { Int($0.value.rounded()) } ?? toolpath.layerCount }

    private static func text(layer k: Int, of toolpath: Toolpath) -> String {
        let n = toolpath.layerCount
        guard n > 0 else { return L10n.t("Top view") }
        let z = toolpath.layerZ[min(max(k, 1), n) - 1]
        return "\(L10n.t("Layer")) \(min(max(k, 1), n)) / \(n) · Z \(Format.number(Double(z), decimals: 2)) mm"
    }

    private func updateLabel() {
        label.stringValue = Self.text(layer: layerLimit, of: toolpath)
    }

    private func sliderMoved() {
        updateLabel()
        requestRender()
    }

    override func layout() {
        super.layout()
        image.frame = bounds
        if cluster != nil {
            image.fitInsets.bottom = max(16, FloatingCluster.canvasInset(for: bounds.size))
        } else {
            let ls = label.fittingSize
            label.frame = NSRect(x: 12, y: 8, width: ls.width + 4, height: ls.height)
            image.fitInsets.bottom = 40
        }
        image.layoutSubtreeIfNeeded()
        requestRender()
    }

    private func requestRender() {
        let size = image.fitRect.size
        guard size.width >= 8, size.height >= 8 else { return }
        let request = Request(layers: layerLimit, size: size, scale: window?.backingScaleFactor ?? 2)
        guard request != wanted else { return }
        wanted = request
        if !busy { render(request, complete: false) }
    }

    /// Off the main thread: first a quick picture, then (when that had to leave layers out) all of it.
    private func render(_ request: Request, complete: Bool) {
        busy = true
        let tp = toolpath
        var style = ToolpathRaster.Style()
        style.filament = filament
        style.lineWidth = request.scale >= 2 ? 2 : 1
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let output = ToolpathRaster.render(tp, width: Int(min(request.size.width * request.scale, 4096)), height: Int(min(request.size.height * request.scale, 4096)),
                                               layerLimit: request.layers, style: style, maxSteps: complete ? .max : ToolpathRaster.quickSteps,
                                               deadline: Deadline(seconds: complete ? 20 : 1))
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                if let output { self.image.setImage(output.image) }
                if let next = self.wanted, next != request {
                    self.render(next, complete: false)
                } else if output?.complete == false && !complete {
                    self.render(request, complete: true)
                }
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
    }
}

/// 2D drawing (DXF, HP-GL) with zoom (scroll/pinch) and pan (drag); double-click resets.
final class VectorCanvas: NSView {
    let drawing: VectorDrawing
    private var zoom: CGFloat = 1
    private var pan = CGPoint.zero

    init(drawing: VectorDrawing) {
        self.drawing = drawing
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    override func draw(_ dirtyRect: NSRect) {
        let bg = isDark ? NSColor(white: 0.11, alpha: 1) : NSColor.white
        bg.setFill()
        bounds.fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let fg = isDark ? CGColor(gray: 0.92, alpha: 1) : CGColor(gray: 0.08, alpha: 1)
        let rect = bounds.insetBy(dx: 20, dy: 20)
        let zoomed = CGRect(x: rect.midX - rect.width * zoom / 2 + pan.x, y: rect.midY - rect.height * zoom / 2 + pan.y,
                            width: rect.width * zoom, height: rect.height * zoom)
        ctx.saveGState()
        ctx.clip(to: bounds)
        drawing.draw(in: ctx, rect: zoomed, foreground: fg, lightBackground: !isDark, lineWidth: 1)
        ctx.restoreGState()
    }

    override func scrollWheel(with event: NSEvent) {
        let dy = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)
        zoomBy(exp(dy), at: convert(event.locationInWindow, from: nil))
    }

    override func magnify(with event: NSEvent) {
        zoomBy(1 + event.magnification, at: convert(event.locationInWindow, from: nil))
    }

    private func zoomBy(_ f: CGFloat, at p: CGPoint) {
        let nz = min(max(zoom * f, 0.2), 200)
        let k = nz / zoom
        let c = CGPoint(x: bounds.midX + pan.x, y: bounds.midY + pan.y)
        pan.x += (c.x - p.x) * (k - 1)
        pan.y += (c.y - p.y) * (k - 1)
        zoom = nz
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { zoom = 1; pan = .zero; needsDisplay = true }
    }

    override func mouseDragged(with event: NSEvent) {
        pan.x += event.deltaX
        pan.y -= event.deltaY
        needsDisplay = true
    }
}
