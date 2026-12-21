import AppKit
import Core
import RenderKit

/// Draws a scene fitted into its bounds (no WebKit). Pinch/zoom comes from `SceneCanvas`.
public final class SceneView: NSView {
    public var scene: DiagramScene { didSet { needsDisplay = true } }
    public var padding: CGFloat = 16
    /// Extra room kept free at the bottom (a floating cluster); the background still fills it.
    public var bottomInset: CGFloat = 0 { didSet { if bottomInset != oldValue { needsDisplay = true } } }
    /// Small diagrams are enlarged at most this much when fitted.
    public var maxScale: CGFloat = 2
    /// Time one repaint may take.
    var drawBudget: TimeInterval = Limits.previewFirstContentBudget * 0.5

    public init(scene: DiagramScene, frame: NSRect = NSRect(x: 0, y: 0, width: 800, height: 600)) {
        self.scene = scene
        super.init(frame: frame)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    public override var isOpaque: Bool { scene.background != nil }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if scene.background == nil {
            ctx.setFillColor(NSColor.textBackgroundColor.cgColor)
            ctx.fill(bounds)
        }
        var target = bounds.insetBy(dx: min(padding, bounds.width / 4), dy: min(padding, bounds.height / 4))
        if bottomInset > target.minY, bottomInset < bounds.height / 2 { // keeps half the view for the drawing
            target = NSRect(x: target.minX, y: bottomInset, width: target.width, height: target.maxY - bottomInset)
        }
        // Drawing happens on the main thread: stop in time and say so instead of freezing.
        let complete = SceneRenderer.draw(scene, in: ctx, target: target, maxScale: maxScale, fillBackground: true, fillRect: bounds,
                                          deadline: Date().addingTimeInterval(drawBudget))
        if !complete { drawNote(L10n.t("Too much to draw in time; only a part is shown.")) }
    }

    private func drawNote(_ text: String) {
        let label = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.white])
        let size = label.size()
        let box = NSRect(x: 10, y: 10, width: size.width + 16, height: size.height + 8)
        NSColor(white: 0.2, alpha: 0.85).setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
        label.draw(at: NSPoint(x: box.minX + 8, y: box.minY + 4))
    }
}

/// Scroll view with magnification around a `SceneView`: fits the diagram at 1x, pinch or
/// ⌘-scroll to zoom where the host passes those events through.
public final class SceneCanvas: NSScrollView {
    public let sceneView: SceneView

    public init(scene: DiagramScene, frame: NSRect = NSRect(x: 0, y: 0, width: 800, height: 600)) {
        sceneView = SceneView(scene: scene, frame: NSRect(origin: .zero, size: frame.size))
        super.init(frame: frame)
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        borderType = .noBorder
        allowsMagnification = true
        minMagnification = 1
        maxMagnification = 16
        drawsBackground = false
        documentView = sceneView
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    public override func tile() {
        super.tile()
        if magnification <= 1.001 {
            let size = contentView.bounds.size
            if sceneView.frame.size != size { sceneView.frame = NSRect(origin: .zero, size: size) }
        }
    }
}
