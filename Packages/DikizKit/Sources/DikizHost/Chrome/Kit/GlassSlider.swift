// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Controls/GlassSlider.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: RowLabel measured over Dikiz's slider titles.
import AppKit
import SwiftUI

/// How a value arrives from a control.
enum ControlPhase {
    /// The control is held and still moving.
    case drag
    /// It was let go after dragging; the value was already reported.
    case end
    /// One finished change: a key, the wheel, a double click, a typed number.
    case jump
}

/// A thin track that thickens under the pointer, and a glass thumb that swells into a lens while it is held: the track
/// under it is drawn again, magnified, inside the glass. A bubble with the value grows out of the thumb and trails it.
struct GlassSlider: View {
    @Environment(\.look) private var look
    @Environment(\.pageScrolls) private var pageScrolls
    var title: String
    var value: Double
    var scale: SliderScale
    var defaultValue: Double
    var format: (Double) -> String
    var set: (Double, ControlPhase) -> Void

    @State private var isHeld = false
    @State private var isHovered = false
    @State private var isFocused = false
    /// Keys and the wheel show the bubble for a moment.
    @State private var flash = 0
    @State private var isFlashing = false
    /// Positions as fractions of the track; `trail` is the bubble's and lags behind.
    @State private var at: Double
    @State private var trail: Double
    @State private var overshoot: CGFloat = 0
    @State private var grab: CGFloat = 0
    @State private var didMove = false
    /// Where the wheel has brought the thumb, while it turns.
    @State private var wheel: Double?
    @State private var wheelTurn = 0

    static let height: CGFloat = 34
    private static let inset: CGFloat = 13

    init(title: String, value: Double, scale: SliderScale, defaultValue: Double, format: @escaping (Double) -> String, set: @escaping (Double, ControlPhase) -> Void) {
        self.title = title
        self.value = value
        self.scale = scale
        self.defaultValue = defaultValue
        self.format = format
        self.set = set
        _at = State(initialValue: scale.fraction(of: value))
        _trail = State(initialValue: scale.fraction(of: value))
    }

    private var showsBubble: Bool { isHeld || isFlashing }

    var body: some View {
        GeometryReader { box in
            let run = max(1, box.size.width - 2 * Self.inset)
            ZStack {
                Animated(CGFloat(at)) { at in
                    let x = Self.inset + at * run + overshoot
                    ZStack {
                        track(x: x, width: box.size.width)
                        ticks(x: x, run: run)
                        GlassEffectContainer(spacing: 9) {
                            ZStack {
                                thumb(x: x, at: at, run: run)
                                if showsBubble {
                                    Animated(CGFloat(trail)) { trail in
                                        bubble(x: Self.inset + trail * run + overshoot, lag: (at - trail) * run)
                                    }
                                    .transition(look.reduceMotion ? .opacity : .asymmetric(
                                        insertion: .offset(y: 30).combined(with: .scale(scale: 0.35)).combined(with: .opacity),
                                        removal: .offset(y: 24).combined(with: .scale(scale: 0.5)).combined(with: .opacity)))
                                }
                            }
                            .frame(width: box.size.width, height: Self.height)
                        }
                    }
                }
                .accessibilityHidden(true)
                PointerSurface(
                    voice: ControlVoice(role: .slider, label: title, value: format(value)),
                    onDown: { down($0, run: run) },
                    onDrag: { drag($0, run: run) },
                    onUp: { _ in up() },
                    onHover: { point in withAnimation(look.swell) { isHovered = point != nil } },
                    onScroll: { scroll($0, run: run) },
                    onKey: key,
                    onFocus: { isFocused = $0 },
                    onAdjust: { jump(scale.stepped(value, by: $0)) }
                )
            }
        }
        .frame(height: Self.height)
        .zIndex(showsBubble ? 10 : 0)
        .onChange(of: value) { _, new in
            guard !isHeld, wheel == nil else { return }
            withAnimation(look.settle) { at = scale.fraction(of: new) }
            withAnimation(look.spring(0.42, 0.7)) { trail = scale.fraction(of: new) }
        }
    }

    // MARK: drawing

    private var thickness: CGFloat { isHeld ? 9 : isHovered ? 8 : 5 }

    private func track(x: CGFloat, width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            // Plain layers only: a shape that has to be drawn (an inner shadow, a canvas) and changes with every frame
            // makes the main thread wait for the window server, and the thumb stutters.
            Capsule().fill(look.well)
            Capsule().strokeBorder(look.wellRim, lineWidth: look.increasedContrast ? 1 : 0.5)
            Capsule()
                .fill(LinearGradient(colors: [look.accent.opacity(0.55), look.accent], startPoint: .leading, endPoint: .trailing))
                .overlay(alignment: .top) {
                    Capsule().fill(.white.opacity(look.dark ? 0.28 : 0.35)).frame(height: 1).padding(.horizontal, 3).padding(.top, 1)
                }
                .frame(width: max(thickness, min(width, x)))
        }
        .frame(width: width, height: thickness)
    }

    /// Small marks below the track; they rise a little when the thumb comes near.
    private func ticks(x: CGFloat, run: CGFloat) -> some View {
        ForEach(scale.magnets, id: \.self) { magnet in
            let mark = Self.inset + scale.fraction(of: magnet) * run
            let near = max(0, 1 - abs(mark - x) / 34)
            Capsule()
                .fill(mark <= x + 0.5 ? look.accent.opacity(0.9) : look.label3)
                .frame(width: 2, height: 4 + 3 * near)
                .position(x: mark, y: Self.height / 2 + 12.5 + 1.5 * near)
                .opacity(isHovered || isHeld || isFlashing ? 1 : 0.7)
        }
    }

    private func thumb(x: CGFloat, at: CGFloat, run: CGFloat) -> some View {
        let squeeze = min(10, abs(overshoot))
        let size = isHeld ? CGSize(width: 52 - squeeze, height: 31 + squeeze * 0.35)
            : isHovered ? CGSize(width: 29, height: 20) : CGSize(width: 26, height: 17)
        return GlassDrop(size: size, glaze: isHeld ? 0.04 : isHovered ? 0.8 : 0.92, outlined: true) {
            LensTrack(at: at, run: run, scale: scale, accent: look.accent, rest: look.dark ? .white.opacity(0.22) : .black.opacity(0.16), mark: look.label2)
                .opacity(isHeld ? 1 : 0)
        }
        .overlay { FocusHalo(shape: Capsule(), isOn: isFocused) }
        .position(x: x, y: Self.height / 2)
    }

    private func bubble(x: CGFloat, lag: CGFloat) -> some View {
        Text(format(value))
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .contentTransition(.identity)
            .foregroundStyle(look.label)
            .fixedSize()
            .padding(.horizontal, 11)
            .frame(height: 27)
            .background(Capsule().fill(look.dark ? Color.black.opacity(0.3) : .white.opacity(0.5)))
            .overlay(Rim(shape: Capsule(), isMoving: true))
            .glassEffect(.clear, in: .capsule)
            // It leans back like something carried through water.
            .rotationEffect(.degrees(look.reduceMotion ? 0 : min(14, max(-14, Double(-lag) * 0.7))), anchor: .bottom)
            .position(x: x, y: Self.height / 2 - 37)
    }

    // MARK: input

    private func down(_ press: PointerSurface.Press, run: CGFloat) {
        if press.clicks == 2 {
            jump(defaultValue)
            return
        }
        let thumbX = Self.inset + at * run
        // Taking the thumb itself must not move it; a press beside it brings it over.
        grab = abs(press.point.x - thumbX) <= 16 ? press.point.x - thumbX : 0
        didMove = false
        withAnimation(look.swell) { isHeld = true }
        if grab == 0 { move(to: press.point.x, run: run, animation: look.settle) }
    }

    private func drag(_ press: PointerSurface.Press, run: CGFloat) {
        guard isHeld else { return }
        move(to: press.point.x - grab, run: run, animation: look.follow)
    }

    private func move(to x: CGFloat, run: CGFloat, animation: Animation?) {
        let raw = Double((x - Self.inset) / run)
        let beyond = raw < 0 ? raw * run : raw > 1 ? (raw - 1) * run : 0
        let shown = scale.pulled(raw)
        let next = scale.settle(min(1, max(0, raw)))
        withAnimation(animation) {
            at = shown
            overshoot = SliderScale.rubberBand(beyond, limit: 11)
        }
        withAnimation(look.spring(0.30, 0.66)) { trail = shown }
        guard next != value else { return }
        didMove = true
        if scale.magnets.contains(next) { Haptics.snap() } else if next == scale.range.lowerBound || next == scale.range.upperBound { Haptics.level() }
        set(next, .drag)
    }

    private func up() {
        guard isHeld else { return }
        withAnimation(look.swell) { isHeld = false }
        withAnimation(look.settle) {
            at = scale.fraction(of: value)
            overshoot = 0
        }
        withAnimation(look.settle) { trail = scale.fraction(of: value) }
        if didMove { set(value, .end) }
    }

    private func jump(_ next: Double) {
        showBubbleBriefly()
        // No comparison with `value`: it can be one event old, and the model ignores what does not change anything.
        set(next, .jump)
    }

    private func showBubbleBriefly() {
        flash += 1
        let mine = flash
        withAnimation(look.swell) { isFlashing = true }
        Task {
            try? await Task.sleep(for: .seconds(0.9))
            if mine == flash { withAnimation(look.settle) { isFlashing = false } }
        }
    }

    private func key(_ event: NSEvent) -> Bool {
        let many = event.modifierFlags.contains(.shift) ? 5 : 1
        switch event.arrow {
        case .left, .down: jump(scale.stepped(value, by: -many))
        case .right, .up: jump(scale.stepped(value, by: many))
        case nil:
            switch event.keyCode {
            case 115: jump(scale.range.lowerBound) // Home
            case 119: jump(scale.range.upperBound) // End
            case 51, 117: jump(defaultValue) // ⌫
            default: return false
            }
        }
        return true
    }

    private func scroll(_ event: NSEvent, run: CGFloat) -> Bool {
        let sideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        if pageScrolls, !sideways, wheel == nil { return false }
        guard event.momentumPhase.isEmpty else { return true }
        // The way the fingers move, whatever the scroll direction setting says.
        let natural: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let travel = sideways ? event.scrollingDeltaX * natural : -event.scrollingDeltaY * natural
        if event.hasPreciseScrollingDeltas {
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                endWheel()
                return true
            }
            guard travel != 0 else { return true }
            let raw = min(1, max(0, (wheel ?? scale.fraction(of: value)) + Double(travel / run)))
            wheel = raw
            showBubbleBriefly()
            withAnimation(look.follow) { at = scale.pulled(raw) }
            withAnimation(look.spring(0.30, 0.66)) { trail = scale.pulled(raw) }
            let next = scale.settle(raw)
            if next != value {
                if scale.magnets.contains(next) { Haptics.snap() }
                set(next, .drag)
            }
            if event.phase.isEmpty {
                // Some mice scroll smoothly but never say when they stop.
                wheelTurn += 1
                let mine = wheelTurn
                Task {
                    try? await Task.sleep(for: .seconds(0.25))
                    if mine == wheelTurn { endWheel() }
                }
            }
        } else if travel != 0 {
            jump(scale.stepped(value, by: travel > 0 ? 1 : -1))
        }
        return true
    }

    private func endWheel() {
        guard wheel != nil else { return }
        wheel = nil
        set(value, .end)
        withAnimation(look.settle) {
            at = scale.fraction(of: value)
            trail = scale.fraction(of: value)
        }
    }
}

/// What the lens shows: the track again, bulging in the middle and thinning towards the rim, with the magnified ticks.
private struct LensTrack: View {
    var at: CGFloat
    var run: CGFloat
    var scale: SliderScale
    var accent: Color
    var rest: Color
    var mark: Color

    private static let zoom: CGFloat = 1.7

    var body: some View {
        GeometryReader { box in
            let middle = CGPoint(x: box.size.width / 2, y: box.size.height / 2), front = LensBand.half(0)
            ZStack(alignment: .topLeading) {
                LensBand(isFilled: false).fill(rest)
                ForEach(scale.magnets, id: \.self) { magnet in
                    let x = middle.x + (scale.fraction(of: magnet) - at) * run * Self.zoom
                    Capsule().fill(mark).frame(width: 2.4, height: 8)
                        .position(x: min(box.size.width + 4, max(-4, x)), y: middle.y)
                }
                LensBand(isFilled: true).fill(accent)
                Ellipse().fill(.white.opacity(0.5)).frame(width: front * 0.9, height: front * 0.5)
                    .position(x: middle.x, y: middle.y - front * 0.47)
            }
        }
    }
}

/// The magnified track. The filled part ends in a round front right in the middle of the lens.
private struct LensBand: Shape {
    var isFilled: Bool

    /// Half its height at a distance from the middle, −1…1.
    static func half(_ u: CGFloat) -> CGFloat { 4.5 + 4.2 * (1 - min(1, u * u)) }

    func path(in rect: CGRect) -> Path {
        let w = rect.width / 2, end = isFilled ? rect.midX : rect.maxX
        let xs = Array(stride(from: rect.minX, to: end, by: 3)) + [end]
        func half(_ x: CGFloat) -> CGFloat { Self.half((x - rect.midX) / w) }
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY - half(rect.minX)))
        for x in xs { path.addLine(to: CGPoint(x: x, y: rect.midY - half(x))) }
        if isFilled {
            path.addArc(center: CGPoint(x: end, y: rect.midY), radius: half(end), startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
        }
        for x in xs.reversed() { path.addLine(to: CGPoint(x: x, y: rect.midY + half(x))) }
        path.closeSubpath()
        return path
    }
}

/// The label in front of a slider or a row of choices. Every such label of the window shares one column, as wide as the
/// longest of them in the language shown (`width`), so that the controls after them line up in every section.
struct RowLabel: View {
    @Environment(\.look) private var look
    var text: String

    static let least: CGFloat = 80, most: CGFloat = 116

    @MainActor static var width: CGFloat {
        // Dikiz's slider titles, in the language shown.
        let titles = [L10n.text(.fontSizeLabel)]
        let widest = SegmentFit.measure(titles, size: 13, weight: .regular).max() ?? 0
        return min(most, max(least, ceil(widest) + 4))
    }

    var body: some View {
        // Longer than the widest column: smaller type before an ellipsis.
        Text(text).font(.system(size: 13)).foregroundStyle(look.label).lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: Self.width, alignment: .leading)
            .fitsWhole(text, size: 13, minimumScale: 0.8)
            .accessibilityHidden(true)
    }
}

/// Label, slider and the value, which can be clicked and typed.
struct SliderRow: View {
    @Environment(\.look) private var look
    var title: String
    var value: Double
    var scale: SliderScale
    var defaultValue: Double
    var decimals = 0
    /// What one shown unit is in the value's own unit (0.01 for percent).
    var unit = 1.0
    var format: (Double) -> String
    var set: (Double, ControlPhase) -> Void

    var body: some View {
        HStack(spacing: 10) {
            RowLabel(text: title)
            GlassSlider(title: title, value: value, scale: scale, defaultValue: defaultValue, format: format, set: set)
            ValueField(title: title, text: format(value), digits: Readout.plain(value / unit, decimals: decimals), decimals: decimals) {
                set(scale.quantised($0 * unit), .jump)
            }
        }
        .frame(height: 38)
    }
}
