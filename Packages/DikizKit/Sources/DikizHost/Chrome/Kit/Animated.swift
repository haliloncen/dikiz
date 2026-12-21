// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Controls/Animated.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: `@MainActor Animatable` (Swift 6 isolated conformance) is plain `Animatable` in Swift 5 mode.
import SwiftUI

/// Hands a value to its content frame by frame while it animates. Two of them nested let two edges of one shape run on
/// different springs, which a single animatable shape cannot do.
struct Animated<Content: View>: View, Animatable {
    var value: CGFloat
    @ViewBuilder var content: (CGFloat) -> Content

    init(_ value: CGFloat, @ViewBuilder content: @escaping (CGFloat) -> Content) {
        self.value = value
        self.content = content
    }

    var animatableData: CGFloat {
        get { value }
        set { value = newValue }
    }

    var body: some View { content(value) }
}

/// A capsule between two x positions, for masks.
struct LensShape: Shape {
    var minX: CGFloat
    var maxX: CGFloat
    /// Distance from the top and bottom of the rect; negative grows beyond it.
    var inset: CGFloat
    /// Everything but the capsule (fill with even-odd).
    var isHole = false

    func path(in rect: CGRect) -> Path {
        let lens = CGRect(x: min(minX, maxX), y: rect.minY + inset, width: abs(maxX - minX), height: max(0, rect.height - 2 * inset))
        var path = Path(roundedRect: lens, cornerRadius: min(lens.width, lens.height) / 2, style: .continuous)
        if isHole { path.addRect(rect.insetBy(dx: -20, dy: -20)) }
        return path
    }
}

/// The glass body of a knob or lens. `glaze` is the milky white it has at rest; without it the glass is clear.
/// `inside` lies in the glass and stays sharp: a glass container lifts its glass above every sibling, so anything drawn
/// beside it would end up below, blurred.
///
/// `outlined`: on a light look a white drop over a pale track and a pale page has nothing to tell it apart (the settings
/// window's review), so it gets a grey edge and a closer, darker shadow; both fade with the glaze, and a held, clear lens
/// shows the track it magnifies instead. A plain stroke, not a gradient, so moving it redraws nothing (see `Rim`).
struct GlassDrop<Inside: View>: View {
    @Environment(\.look) private var look
    var size: CGSize
    var glaze: Double
    var tone = Color.white
    var outlined = false
    @ViewBuilder var inside: Inside

    /// The edge's darkness at full glaze on a light look; more with Increase Contrast.
    static func edge(increasedContrast: Bool) -> Double { increasedContrast ? 0.7 : 0.53 }

    private var edged: Bool { outlined && !look.dark }

    var body: some View {
        Capsule()
            .fill(LinearGradient(colors: [tone.opacity(glaze), tone.opacity(glaze * 0.82)], startPoint: .top, endPoint: .bottom))
            .overlay { inside.clipShape(Capsule()) }
            .overlay(Rim(shape: Capsule(), strength: 1 - glaze * 0.55, isMoving: true))
            .overlay {
                if edged {
                    Capsule().strokeBorder(.black.opacity(Self.edge(increasedContrast: look.increasedContrast) * glaze), lineWidth: 1)
                }
            }
            .frame(width: max(1, size.width), height: max(1, size.height))
            .glassEffect(.clear, in: .capsule)
            .shadow(color: .black.opacity(look.dark ? 0.34 : edged ? 0.2 + 0.14 * glaze : 0.2), radius: edged ? 2 : 3.5, y: edged ? 1 : 1.5)
    }
}

extension GlassDrop where Inside == EmptyView {
    init(size: CGSize, glaze: Double, tone: Color = .white, outlined: Bool = false) {
        self.init(size: size, glaze: glaze, tone: tone, outlined: outlined) { EmptyView() }
    }
}
