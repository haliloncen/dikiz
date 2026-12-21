import AppKit
import SwiftUI

/// Something is running: a small turning arc in a quiet text colour, the kit's own, so that no stock `ProgressView`
/// stands among the glass controls.
///
/// Core Animation turns it in the render server, so nothing ticks in the app; it asks for at most 30 pictures a second
/// (`BusyMarkView.frameRate`: the window server pays per composed picture), and turns only
/// while it is in a window. Under Reduce Motion it stands still: the words beside it say what runs. VoiceOver skips it.
struct BusyMark: NSViewRepresentable {
    @Environment(\.look) private var look
    var size: CGFloat = 12
    /// The arc's colour; nil: `look.label2`.
    var color: Color?

    func makeNSView(context _: Context) -> BusyMarkView { BusyMarkView() }

    func updateNSView(_ view: BusyMarkView, context _: Context) {
        view.update(color: NSColor(color ?? look.label2), still: look.reduceMotion)
    }

    func sizeThatFits(_: ProposedViewSize, nsView _: BusyMarkView, context _: Context) -> CGSize? { CGSize(width: size, height: size) }
}

final class BusyMarkView: NSView {
    static let spin = "spin"
    /// One turn.
    static let period: CFTimeInterval = 1.0
    /// At most 30 pictures a second; the system may give fewer.
    static let frameRate = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)

    let arc = CAShapeLayer()
    private var isStill = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        arc.fillColor = nil
        arc.lineWidth = 1.75
        arc.lineCap = .round
        arc.strokeEnd = 0.72
        layer?.addSublayer(arc)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arc.frame = bounds
        let inset = arc.lineWidth / 2 + 0.25
        arc.path = CGPath(ellipseIn: bounds.insetBy(dx: inset, dy: inset), transform: nil)
        CATransaction.commit()
    }

    func update(color: NSColor, still: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var cg = color.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { cg = color.cgColor }
        arc.strokeColor = cg
        CATransaction.commit()
        isStill = still
        follow()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        follow()
    }

    /// Turning: in a window and not under Reduce Motion.
    var isTurning: Bool { arc.animation(forKey: Self.spin) != nil }

    /// The pictures a second the turn asks for (tests).
    var turningFrameRate: CAFrameRateRange? { (arc.animation(forKey: Self.spin) as? CABasicAnimation)?.preferredFrameRateRange }

    private func follow() {
        let wanted = window != nil && !isStill
        guard wanted != isTurning else { return }
        if wanted {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = -2 * Double.pi
            turn.duration = Self.period
            turn.repeatCount = .infinity
            turn.isRemovedOnCompletion = false
            turn.preferredFrameRateRange = Self.frameRate
            arc.add(turn, forKey: Self.spin)
        } else {
            arc.removeAnimation(forKey: Self.spin)
        }
    }

    override func isAccessibilityElement() -> Bool { false }
    override func hitTest(_: NSPoint) -> NSView? { nil }
}
