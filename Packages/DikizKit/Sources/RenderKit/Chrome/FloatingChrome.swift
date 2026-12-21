import AppKit

/// One floating surface with `content` on it: system glass (with the settings window's rim over it), solid or
/// painted, whichever `ChromeEnvironment.current` asks for. Everything on it uses fills, never another glass view.
///
/// Set the frame from outside; the content fills it. Previews normally use `FloatingCluster`, which
/// places one of these over a canvas.
public final class FloatingChrome: NSView {
    public enum Shape: Equatable, Sendable {
        /// Half the shorter side; a circle when the frame is square.
        case capsule
        case rounded(CGFloat)

        func radius(in size: CGSize) -> CGFloat {
            let half = min(size.width, size.height) / 2
            switch self {
            case .capsule: return max(0, half)
            case .rounded(let r): return max(0, min(r, half))
            }
        }

        func path(in rect: NSRect) -> NSBezierPath {
            let r = radius(in: rect.size)
            return NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
        }
    }

    public let content: NSView
    public let role: ChromeRole
    public var shape: Shape { didSet { needsLayout = true } }
    /// The mode it is drawn in.
    public private(set) var mode: ChromeMode
    /// The glass view or the drawn surface below the content.
    private(set) var backing = NSView()
    /// Glass mode: the rim over the glass (`GlassRim`), above the content and never hit. nil in the other modes.
    private(set) var rim: GlassRimView?

    public init(content: NSView, shape: Shape = .capsule, role: ChromeRole = .cluster) {
        self.content = content
        self.shape = shape
        self.role = role
        mode = ChromeEnvironment.current
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: DikizStyle.Size.clusterHeight))
        clipsToBounds = false
        build()
        ChromeEnvironment.observe(self, #selector(chromeChanged))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func chromeChanged() {
        let next = ChromeEnvironment.current
        if next == mode { return refreshColours() }
        mode = next
        build()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColours()
    }

    private func build() {
        (backing as? NSGlassEffectView)?.contentView = nil
        content.removeFromSuperview()
        backing.removeFromSuperview()
        rim?.removeFromSuperview()
        rim = nil
        content.autoresizingMask = [.width, .height]
        content.translatesAutoresizingMaskIntoConstraints = true
        switch mode {
        case .glass:
            let glass = NSGlassEffectView()
            glass.style = .regular
            if role == .prominent { glass.tintColor = DikizStyle.accent }
            glass.contentView = content // in the glass, not behind it: the system keeps it legible
            backing = glass
        case .solid, .painted:
            backing = DrawnSurface(painted: mode == .painted, role: role)
        }
        addSubview(backing)
        if content.superview == nil { addSubview(content) }
        if mode == .glass {
            // The settings window's rim over the glass: light from the top left (GlassRim).
            let rim = GlassRimView(frame: bounds)
            rim.shape = shape
            addSubview(rim)
            self.rim = rim
        }
        refreshColours()
        place()
    }

    private func refreshColours() {
        if let surface = backing as? DrawnSurface { surface.needsDisplay = true }
        rim?.needsDisplay = true
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        place()
    }

    public override func layout() {
        super.layout()
        place()
    }

    /// Frames and corners without the implicit animation layers would give them.
    private func place() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let radius = shape.radius(in: bounds.size)
        switch mode {
        case .glass:
            backing.frame = bounds
            (backing as? NSGlassEffectView)?.cornerRadius = radius
            rim?.frame = bounds
            rim?.shape = shape
        case .solid, .painted:
            let margin = Painted.shadowMargin
            backing.frame = bounds.insetBy(dx: -margin, dy: -margin)
            (backing as? DrawnSurface)?.shape = shape
        }
        if mode != .glass { content.frame = bounds }
    }

    // Clicks between two controls stay on the surface: they must not turn the model below it.
    public override func mouseDown(with event: NSEvent) {}
    public override func mouseDragged(with event: NSEvent) {}
    public override func mouseUp(with event: NSEvent) {}
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override var mouseDownCanMoveWindow: Bool { false }
}

/// Solid or painted surface; larger than the shape by `Painted.shadowMargin` on every side.
private final class DrawnSurface: NSView {
    let painted: Bool
    let role: ChromeRole
    var shape: FloatingChrome.Shape = .capsule { didSet { if shape != oldValue { needsDisplay = true } } }

    init(painted: Bool, role: ChromeRole) {
        self.painted = painted
        self.role = role
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: Painted.shadowMargin, dy: Painted.shadowMargin)
        if painted {
            Painted.drawCluster(in: rect, shape: shape, appearance: effectiveAppearance, role: role)
        } else {
            Painted.drawSolid(in: rect, shape: shape, appearance: effectiveAppearance, role: role)
        }
    }
}
