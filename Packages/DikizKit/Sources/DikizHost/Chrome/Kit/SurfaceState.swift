// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/SurfaceState.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: findField (⌘F); SurfaceMetrics is not ported (no pane measures against the old surface).
import AppKit
import Observation
import SwiftUI

/// What the AppKit side and the SwiftUI side of the settings window share (`SettingsWindowView` and its controls): where
/// an open list may hang, who holds the keys, the accessibility overrides.
@MainActor
@Observable
final class SurfaceState {
    /// What the pane has room for.
    var available = CGSize(width: SettingsWindowMetrics.defaultSize.width - SettingsWindowMetrics.sidebar, height: .infinity)
    /// false once the view has left its window: whatever was being typed is over.
    var isShown = false
    /// Controls that want every key right now.
    @ObservationIgnored var keyHolders = 0
    var reduceMotion: Bool?
    var increaseContrast: Bool?
    var reduceTransparency: Bool?
    /// The list a pop-up control has open (`GlassPopUp`), drawn over the whole window by `PopUpLayer`; nil while none is.
    var popUp: PopUpSession? {
        // `@Observable` tells observers in `willSet`; the second, empty mutation tells them again once the value is in,
        // for views that read it during the first.
        didSet {
            guard popUp !== oldValue else { return }
            // However it went (a choice, Escape, the window closing), the list that was open is over.
            oldValue?.end()
            _$observationRegistrar.withMutation(of: self, keyPath: \.popUp) {}
            onPopUp?(popUp != nil)
        }
    }
    /// The window's size as `PopUpLayer` measured it: where an open list may hang.
    var room: CGSize = .zero
    @ObservationIgnored var onPopUp: ((Bool) -> Void)?
    @ObservationIgnored var onClose: (() -> Void)?
    /// ⌘F: the shown section's search field takes the keyboard (Diagnostics sets it while it is shown); nil: ⌘F does
    /// nothing.
    @ObservationIgnored var findField: (() -> Void)?
    /// Where the words that are not a control stand (`tellsWhere`), from the window's top left; for the tests' budgets
    /// (VoiceOver's tree of a window that is never shown is empty).
    @ObservationIgnored var textFrames: [String: CGRect] = [:]
    /// The labels that must stand whole (`fitsWhole`: a button's or a switch's title, a caption), with where they stand
    /// and how they are set; for the tests' check that no language cuts one with "…".
    @ObservationIgnored var titleFits: [String: TitleFit] = [:]
}

/// Where a label stands and how it is set (`View.fitsWhole`). SwiftUI first makes a line that does not fit smaller, down
/// to `minimumScale`, and only then cuts it with "…": a label is whole when its words, set `size` × `minimumScale`,
/// fit `lines` lines of the frame's width.
struct TitleFit: Equatable {
    var frame: CGRect
    var size: CGFloat
    var weight: NSFont.Weight
    var minimumScale: CGFloat
    var lines: Int
}

extension View {
    /// Tells the window where these words stand (`SurfaceState.textFrames`): a note or a sentence the tests hold to the
    /// pane's column, as they hold the controls.
    func tellsWhere(_ words: String) -> some View { modifier(TextPlace(words: words)) }
}

extension View {
    /// Tells the window where this label stands and how it is set (`SurfaceState.titleFits`): the tests hold it to its
    /// frame, so that no language cuts it. Pass what the `Text` is set with.
    func fitsWhole(_ words: String, size: CGFloat, weight: NSFont.Weight = .regular, minimumScale: CGFloat = 1, lines: Int = 1) -> some View {
        modifier(TitlePlace(words: words, size: size, weight: weight, minimumScale: minimumScale, lines: lines))
    }
}

private struct TitlePlace: ViewModifier {
    @Environment(\.surface) private var surface
    var words: String
    var size: CGFloat
    var weight: NSFont.Weight
    var minimumScale: CGFloat
    var lines: Int

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PopUpLayer.space)) } action: {
                surface?.titleFits[words] = TitleFit(frame: $0, size: size, weight: weight, minimumScale: minimumScale, lines: lines)
            }
            .onDisappear { surface?.titleFits[words] = nil }
    }
}

private struct TextPlace: ViewModifier {
    @Environment(\.surface) private var surface
    var words: String

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PopUpLayer.space)) } action: { surface?.textFrames[words] = $0 }
            .onDisappear { surface?.textFrames[words] = nil }
    }
}

final class FirstMouseHostingView<Root: View>: NSHostingView<Root> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}
