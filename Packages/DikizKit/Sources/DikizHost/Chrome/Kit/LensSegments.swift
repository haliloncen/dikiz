// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Controls/LensSegments.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: `help` (VoiceOver and the tooltip); it lives in DikizHost/Chrome/Kit (module DikizHost).
import AppKit
import SwiftUI

/// A few choices in a well, and a glass lens on the chosen one. The lens travels with its front edge ahead of its back
/// edge, so it stretches on the way; it can be picked up and carried. Text under the lens is brighter and a touch larger.
/// Slots are as wide as their labels plus an even share of what is left (`SegmentFit`), so labels are evenly spaced
/// and a long one is never cut by the lens.
struct LensSegments<Choice: Hashable>: View {
    @Environment(\.look) private var look
    var title: String
    var choices: [(Choice, String)]
    var selection: Choice
    /// Medium weight; smaller only when the labels do not fit.
    var textSize: CGFloat = 12.5
    var height: CGFloat = 32
    /// What VoiceOver reads after a pause, and the tooltip.
    var help: String? = nil
    var select: (Choice) -> Void

    @State private var left: CGFloat?
    @State private var right: CGFloat?
    @State private var isHeld = false
    @State private var isFocused = false
    @State private var hovered: Int?
    @State private var grab: CGFloat = 0
    @State private var carried = false

    private var index: Int { choices.firstIndex { $0.0 == selection } ?? 0 }

    var body: some View {
        GeometryReader { box in
            let fit = SegmentFit(labels: SegmentFit.measure(choices.map(\.1), size: textSize), width: box.size.width)
            ZStack {
                Well(shape: Capsule())
                Animated(left ?? fit.minX(index)) { left in
                    Animated(right ?? fit.maxX(index)) { right in
                        lens(left: left, right: right, fit: fit, size: box.size)
                    }
                }
                .accessibilityHidden(true)
                FocusHalo(shape: Capsule(), isOn: isFocused)
                PointerSurface(
                    voice: ControlVoice(role: .radioGroup, label: title, value: choices[index].1, help: help),
                    choices: choices.indices.map { i in
                        VoiceChoice(label: choices[i].1, isSelected: i == index, frame: CGRect(x: fit.minX(i), y: 0, width: fit.width(i), height: height))
                    },
                    onDown: { down($0.point, fit: fit) },
                    onDrag: { drag($0.point, fit: fit) },
                    onUp: { _ in up(fit: fit) },
                    onHover: { point in
                        let over = point.map { fit.slot(at: $0.x) }
                        if over != hovered { withAnimation(look.fade) { hovered = over } }
                    },
                    onKey: { event in
                        switch event.arrow {
                        case .left: step(-1)
                        case .right: step(1)
                        default: return false
                        }
                        return true
                    },
                    onFocus: { isFocused = $0 },
                    onAdjust: step,
                    onChoose: { select(choices[$0].0) }
                )
            }
            .onChange(of: index) { travel(to: index, fit: fit) }
            .onChange(of: fit) {
                left = nil
                right = nil
            }
        }
        .frame(height: height)
    }

    private func lens(left: CGFloat, right: CGFloat, fit: SegmentFit, size: CGSize) -> some View {
        let inset = isHeld ? -2.5 : SegmentFit.inset
        let middle = (left + right) / 2
        // Stretching thins it, like a drop that is pulled along.
        let stretch = min(4, max(0, (right - left - fit.width(around: middle)) * 0.06))
        let lensHeight = height - 2 * inset - 2 * stretch
        let width = max(lensHeight * 0.8, right - left + (isHeld ? 6 : 0))
        let near = fit.slot(at: middle)
        return ZStack {
            labels(fit: fit, lit: nil, width: size.width).mask(LensShape(minX: middle - width / 2, maxX: middle + width / 2, inset: inset + stretch, isHole: true).fill(style: FillStyle(eoFill: true)))
            GlassEffectContainer(spacing: 0) {
                GlassDrop(size: CGSize(width: width, height: lensHeight), glaze: look.dark ? (isHeld ? 0.06 : 0.17) : (isHeld ? 0.25 : 0.85))
                    .position(x: middle, y: height / 2)
                    .frame(width: size.width, height: height)
            }
            labels(fit: fit, lit: near, width: size.width)
                .scaleEffect(isHeld ? 1.07 : 1, anchor: UnitPoint(x: middle / max(1, size.width), y: 0.5))
                .mask(LensShape(minX: middle - width / 2 + SegmentFit.mask, maxX: middle + width / 2 - SegmentFit.mask, inset: inset + stretch))
        }
        .frame(width: size.width, height: height)
    }

    /// As wide as the control, so that the masks and the lens share its coordinates.
    private func labels(fit: SegmentFit, lit: Int?, width: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(choices.indices, id: \.self) { i in
                Text(choices[i].1)
                    .font(.system(size: textSize * fit.scale, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(lit != nil ? (look.dark ? Color.white : .black) : hovered == i ? look.label : look.label2)
                    .frame(width: fit.width(i), height: height)
                    .fitsWhole(choices[i].1, size: textSize * fit.scale, weight: .medium)
            }
        }
        .padding(.leading, fit.minX(0))
        .fixedSize()
        .frame(width: width, alignment: .leading)
    }

    // MARK: input

    private func down(_ point: CGPoint, fit: SegmentFit) {
        let target = fit.slot(at: point.x)
        grab = target == index ? point.x - fit.midX(target) : 0
        carried = false
        withAnimation(look.swell) { isHeld = true }
        if target != index { travel(to: target, fit: fit) }
    }

    private func drag(_ point: CGPoint, fit: SegmentFit) {
        guard isHeld else { return }
        carried = true
        let low = fit.midX(0), high = fit.midX(choices.count - 1)
        let wanted = point.x - grab
        let middle = wanted < low ? low + SliderScale.rubberBand(wanted - low, limit: 8)
            : wanted > high ? high + SliderScale.rubberBand(wanted - high, limit: 8) : wanted
        let width = fit.width(around: middle)
        place(middle - width / 2, middle + width / 2, fit: fit, lead: look.spring(0.14, 0.84), trail: look.spring(0.26, 0.8))
    }

    private func up(fit: SegmentFit) {
        guard isHeld else { return }
        withAnimation(look.swell) { isHeld = false }
        let middle = ((left ?? 0) + (right ?? 0)) / 2
        let target = left == nil ? index : fit.slot(at: middle)
        travel(to: target, fit: fit)
        if target != index {
            if carried { Haptics.snap() }
            select(choices[target].0)
        }
    }

    private func step(_ by: Int) {
        let next = index + by
        if choices.indices.contains(next) { select(choices[next].0) }
    }

    private func travel(to target: Int, fit: SegmentFit) {
        place(fit.minX(target), fit.maxX(target), fit: fit, lead: look.lensLead, trail: look.lensTrail)
    }

    private func place(_ newLeft: CGFloat, _ newRight: CGFloat, fit: SegmentFit, lead: Animation?, trail: Animation?) {
        let goesRight = newLeft + newRight > (left ?? newLeft) + (right ?? newRight)
        if left == nil || right == nil {
            // First move: start from where the lens rests.
            left = fit.minX(index)
            right = fit.maxX(index)
        }
        withAnimation(goesRight ? lead : trail) { right = newRight }
        withAnimation(goesRight ? trail : lead) { left = newLeft }
    }
}

/// Where each choice of a `LensSegments` sits: every slot is its label's width plus an equal share of the room that is
/// left, so the space between labels is the same everywhere and no label reaches the lens's rim. When the labels do not
/// fit with `margin` on each side, they all shrink together, down to `smallest`; beyond that the slots share the room in
/// proportion and the labels end in an ellipsis rather than under the rim. A very short label ("一般", "Ja") counts as
/// `leastLabel` wide, so that its lens never shrinks to a sliver beside long neighbours.
struct SegmentFit: Equatable {
    /// From the well's rim to the lens at rest.
    static let inset: CGFloat = 3
    /// The lit label's mask lies this far inside the lens.
    static let mask: CGFloat = 2
    /// Least room between a label and its slot's edges: the mask, the capsule's curve over the letters, a breath.
    static let margin: CGFloat = 6
    static let smallest: CGFloat = 0.8
    /// The narrowest a label counts as when the slots are shared out.
    static let leastLabel: CGFloat = 24

    /// `count + 1` edges: slot `i` runs from `edges[i]` to `edges[i + 1]`.
    private(set) var edges: [CGFloat]
    /// Type size factor for every label.
    private(set) var scale: CGFloat = 1

    /// `labels`: their widths at full size. `width`: the whole control, well included.
    init(labels measured: [CGFloat], width: CGFloat) {
        let labels = measured.map { max($0, Self.leastLabel) }
        let count = CGFloat(max(1, labels.count))
        let room = max(1, width - 2 * Self.inset)
        let total = labels.reduce(0, +)
        if total > 0, total + 2 * count * Self.margin > room {
            scale = min(1, max(Self.smallest, (room - 2 * count * Self.margin) / total))
        }
        let used = total * scale
        let spare = (room - used) / count
        var x = Self.inset
        edges = [x]
        for label in labels.isEmpty ? [0] : labels {
            x += spare >= 0 ? label * scale + spare : label * scale * room / used
            edges.append(x)
        }
    }

    var count: Int { edges.count - 1 }
    func minX(_ i: Int) -> CGFloat { edges[clamp(i)] }
    func maxX(_ i: Int) -> CGFloat { edges[clamp(i) + 1] }
    func midX(_ i: Int) -> CGFloat { (minX(i) + maxX(i)) / 2 }
    func width(_ i: Int) -> CGFloat { maxX(i) - minX(i) }

    /// The slot under `x`; the nearest end outside.
    func slot(at x: CGFloat) -> Int {
        // The inner edges keep their indices: the first one beyond `x` ends the slot before it.
        guard let edge = edges.dropFirst().dropLast().firstIndex(where: { x < $0 }) else { return count - 1 }
        return edge - 1
    }

    /// The lens's width with its middle at `x`: between two slots' middles it goes from one width to the other.
    func width(around x: CGFloat) -> CGFloat {
        guard x > midX(0) else { return width(0) }
        for i in 0 ..< count - 1 where x <= midX(i + 1) {
            let t = (x - midX(i)) / max(1, midX(i + 1) - midX(i))
            return width(i) + (width(i + 1) - width(i)) * t
        }
        return width(count - 1)
    }

    private func clamp(_ i: Int) -> Int { min(count - 1, max(0, i)) }

    /// Labels never change while the app runs; hovering and dragging redraw the control, so each is measured once.
    @MainActor private static var measured: [String: CGFloat] = [:]

    /// Widths of the labels in the weight they are drawn in.
    @MainActor static func measure(_ labels: [String], size: CGFloat, weight: NSFont.Weight = .medium) -> [CGFloat] {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return labels.map { text in
            let key = "\(size)|\(weight.rawValue)|\(text)"
            if let known = measured[key] { return known }
            let width = ceil((text as NSString).size(withAttributes: [.font: font]).width)
            measured[key] = width
            return width
        }
    }
}
