// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Window/SettingsWindowRoot.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: the house palette and the system accent; no sidebar foot, transfer card or hosted About page;
// SectionTile is SidebarTile; Dikiz's sections, each at its own column width, and a filling layout for Try a File; the
// pane's subtitle; a file dropped anywhere opens Try a File.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The window's content: a wash of the house colour over the window's own glass, the sidebar on its glass card at the
/// left, the chosen section's pane at the right with its name (and subtitle) above, and an open list over everything.
struct SettingsWindowRoot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var models: SettingsWindowModels
    var state: SurfaceState
    var nav: WindowState
    /// The pane's top fade: none at rest, the whole fade once the page has scrolled that far.
    @State private var topFade: CGFloat = 0

    /// The window is light or dark by the system's appearance; the accent is the user's.
    private var look: Look {
        Look(base: HousePalette.house(dark: nav.dark), increasedContrast: state.increaseContrast ?? (contrast == .increased),
             reduceMotion: state.reduceMotion ?? reduceMotion, reducedTransparency: state.reduceTransparency ?? reduceTransparency,
             systemAccent: nav.accent)
    }

    var body: some View {
        let look = look
        GeometryReader { geometry in
            let size = geometry.size
            HStack(spacing: 0) {
                SidebarCard(nav: nav) { next in withAnimation(look.fade) { nav.section = next } }
                    .frame(width: SettingsWindowMetrics.sidebar)
                pane(window: size)
                    // The pane's room starts at the card's edge, not at the end of the sidebar's strip: its column is
                    // centred between that edge and the window's (`SettingsWindowMetrics.columnLeft`).
                    .padding(.leading, -SettingsWindowMetrics.inset)
            }
        }
        .background { WindowWash(look: look) }
        .overlay { DropRim(isOn: nav.isDropTarget, radius: 12).padding(4) }
        // An open list hangs over everything, the sidebar included.
        .overlay(alignment: .topLeading) { PopUpLayer(state: state) }
        .coordinateSpace(.named(PopUpLayer.space))
        // A file dropped anywhere on the window opens in Try a File.
        .onDrop(of: [.fileURL], isTargeted: Binding(get: { nav.isDropTarget }, set: { nav.isDropTarget = $0 })) { providers in
            Self.fileURLs(providers) { urls in nav.openFiles?(urls) }
        }
        .onPreferenceChange(PaneSubtitleKey.self) { subtitle in
            MainActor.assumeIsolated { if nav.subtitle != subtitle { nav.subtitle = subtitle } }
        }
        .environment(\.look, look)
        .environment(\.surface, state)
        .environment(\.pageScrolls, nav.paneScrolls)
        .environment(\.colorScheme, look.dark ? .dark : .light)
        .environment(\.locale, L10n.locale)
        .ignoresSafeArea()
    }

    /// The file URLs among dropped items, handed over on the main thread once all are read; false when none is a file.
    static func fileURLs(_ providers: [NSItemProvider], open: @escaping @MainActor ([URL]) -> Void) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        let group = DispatchGroup()
        let collected = DropCollector()
        for provider in files {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url, url.isFileURL { collected.add(url) }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let urls = collected.urls
            MainActor.assumeIsolated { if !urls.isEmpty { open(urls) } }
        }
        return true
    }

    // MARK: the pane

    /// The title and the page in one column, `columnInset` from the pane's leading edge, whatever room the page's scroller
    /// takes (`SettingsWindowMetrics.columnInset`).
    private func pane(window: CGSize) -> some View {
        let section = nav.section
        let width = SettingsWindowMetrics.contentWidth(window: window.width, section: section)
        let inset = SettingsWindowMetrics.columnInset(window: window.width, section: section)
        return VStack(alignment: .leading, spacing: 0) {
            title(section, width: width)
                .padding(.leading, inset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: SettingsWindowMetrics.titleBar, alignment: .bottom)
                .padding(.bottom, SettingsWindowMetrics.titleGap)
            if let testPage = nav.testPage {
                page(section, width: width, inset: inset) { testPage(width) }
            } else {
                switch section.layout {
                case .page:
                    page(section, width: width, inset: inset) { content(section, width: width, height: 0) }
                case .fill:
                    // The whole pane, no outer scroll: the section lays itself out (Try a File's stage takes the rest).
                    content(section, width: width, height: SettingsWindowMetrics.fillHeight(window: window.height))
                        .frame(width: width, height: SettingsWindowMetrics.fillHeight(window: window.height), alignment: .topLeading)
                        .padding(.top, SettingsWindowMetrics.pageTop)
                        .padding(.leading, inset)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .id(section)
                        .transition(.opacity)
                        .onAppear { nav.paneScrolls = false }
                }
            }
        }
        .padding(.bottom, SettingsWindowMetrics.inset)
    }

    /// The section's name in the title bar's strip, where the window is dragged, and after it the pane's subtitle (Try a
    /// File's file name), quieter and cut in its middle when it is long.
    private func title(_ section: SettingsWindowSection, width: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(section.title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(look.label)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
                .accessibilityAddTraits(.isHeader)
            if let subtitle = nav.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(look.label2)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .transition(.opacity)
            }
        }
        .frame(width: width, alignment: .leading)
        // The title stands over the column, as wide as it (the tests hold the column to it).
        .tellsWhere(section.title)
        .id("title-" + section.rawValue)
        .transition(.opacity)
    }

    /// A scrolling page: the section's column, faded out under the title and at the window's lower edge.
    private func page(_ section: SettingsWindowSection, width: CGFloat, inset: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        ScrollView(.vertical) {
            content()
                .frame(width: width, alignment: .topLeading)
                .padding(.top, SettingsWindowMetrics.pageTop)
                .padding(.bottom, 24)
                // From the pane's edge, not centred in the scroll view's clip: a mouse's legacy scroller takes its width
                // from the clip while the page scrolls, and the column would move half of it off its title.
                .padding(.leading, inset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(section)
                .transition(.opacity)
        }
        .scrollIndicators(.automatic)
        .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height > $0.containerSize.height + 0.5 } action: { _, scrolls in
            if nav.paneScrolls != scrolls { nav.paneScrolls = scrolls }
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, height in nav.pageHeight = height }
        .onScrollGeometryChange(for: CGFloat.self) { SettingsWindowMetrics.topFade(scrolledBy: $0.contentOffset.y + $0.contentInsets.top) } action: { _, fade in
            if topFade != fade { topFade = fade }
        }
        .mask {
            // Rows fade out under the title and at the window's lower edge instead of being cut. At rest nothing has gone
            // under the title: the top fades in over the first points of scrolling, so the first caption is never dimmed.
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom).frame(height: topFade)
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: SettingsWindowMetrics.fade)
            }
        }
    }

    @ViewBuilder private func content(_ section: SettingsWindowSection, width: CGFloat, height: CGFloat) -> some View {
        switch section {
        case .general: GeneralSection(store: models.store, maintenance: models.maintenance, width: width, openSystemSettings: models.openExtensionsSettings)
        case .families: FamiliesSection(store: models.store, width: width)
        case .tryFile: TryFileSection(store: models.store, model: models.tryModel, width: width, height: height)
        case .diagnostics: DiagnosticsSection(store: models.store, model: models.diagnostics, width: width)
        case .about: AboutSection(notices: models.notices, updates: models.updates, width: width)
        }
    }
}

/// Collects the URLs of a drop from the providers' callbacks (any thread).
private final class DropCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [URL] = []
    func add(_ url: URL) { lock.withLock { items.append(url) } }
    var urls: [URL] { lock.withLock { items } }
}

/// What the title strip shows after the section's name: a section sets it on its content (`paneSubtitle`).
struct PaneSubtitleKey: PreferenceKey {
    static let defaultValue: String? = nil
    static func reduce(value: inout String?, nextValue: () -> String?) { value = value ?? nextValue() }
}

extension View {
    /// After the section's name in the title strip, quieter: Try a File's file name. nil: nothing.
    func paneSubtitle(_ text: String?) -> some View { preference(key: PaneSubtitleKey.self, value: text) }
}

/// The house palette (the system's appearance) over the window's glass (`SettingsWindowController`'s visual effect view),
/// with a sheen at the top. Reduce Transparency: solid.
private struct WindowWash: View {
    var look: Look

    var body: some View {
        Rectangle().fill(Color(hex: look.base.background, opacity: look.washOpacity))
            .overlay(LinearGradient(colors: [.white.opacity(look.sheen), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: Look.sheenExtent)))
            .accessibilityHidden(true)
    }
}

/// The sidebar's glass card: room for the window's buttons at the top, then the list of sections. Fixed: it never
/// collapses.
private struct SidebarCard: View {
    @Environment(\.look) private var look
    var nav: WindowState
    var select: (SettingsWindowSection) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SidebarMetrics.corner, style: .continuous)
        let list = SidebarMetrics.listWidth
        VStack(alignment: .leading, spacing: 0) {
            SettingsSidebar(nav: nav, width: list, select: select)
                .padding(.top, SettingsWindowMetrics.titleBar - SettingsWindowMetrics.inset)
                .padding(.horizontal, SidebarMetrics.padding)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            // Light: a faint grey over the wash and a hairline, as white on the near-white wash hardly stands apart from
            // the pane.
            shape.fill(look.reducedTransparency ? Color(hex: look.base.background) : look.dark ? Color.white.opacity(0.06) : .black.opacity(0.04))
                .overlay(shape.strokeBorder(look.capsuleEdge.opacity(0.8), lineWidth: 0.5))
                .overlay(Rim(shape: shape, strength: 0.7))
                .glassEffect(look.reducedTransparency ? .identity : .regular, in: shape)
                .accessibilityHidden(true)
        }
        .padding(SettingsWindowMetrics.inset)
    }
}

enum SidebarMetrics {
    static let row: CGFloat = 30
    /// Between groups, with a hairline in the middle.
    static let groupGap: CGFloat = 13
    static let padding: CGFloat = 8
    static let tile: CGFloat = 22
    static let textSize: CGFloat = 13
    static let corner: CGFloat = 16

    /// The list's width inside the card.
    static var listWidth: CGFloat { SettingsWindowMetrics.sidebar - 2 * SettingsWindowMetrics.inset - 2 * padding }

    /// The rows from the top of the list, in the sidebar's coordinates.
    static func frames(width: CGFloat) -> [CGRect] {
        var y: CGFloat = 0
        return SettingsWindowSection.allCases.map { section in
            if section.startsGroup { y += groupGap }
            defer { y += row }
            return CGRect(x: 0, y: y, width: width, height: row)
        }
    }

    /// Room for a section's name in a row of this width: the tile and the padding take the rest.
    static func textRoom(width: CGFloat) -> CGFloat { width - 2 * 8 - tile - 9 }
}

/// The list of sections, one control for the pointer, the keyboard and VoiceOver (a tab group of radio buttons): a click
/// chooses, ↑ ↓ Home End move while it has the keyboard, the lens glides to the choice.
struct SettingsSidebar: View {
    @Environment(\.look) private var look
    var nav: WindowState
    var width: CGFloat
    var select: (SettingsWindowSection) -> Void

    @State private var hover: Int?
    @State private var pressed: Int?
    @State private var isFocused = false

    var body: some View {
        let all = SettingsWindowSection.allCases
        let frames = SidebarMetrics.frames(width: width)
        let selected = all.firstIndex(of: nav.section) ?? 0
        let lens = RoundedRectangle(cornerRadius: 9, style: .continuous)
        ZStack(alignment: .topLeading) {
            ForEach(all.indices.filter { all[$0].startsGroup }, id: \.self) { index in
                Rectangle().fill(look.hairline).frame(width: width - 16, height: 0.5)
                    .offset(x: 8, y: frames[index].minY - SidebarMetrics.groupGap / 2)
            }
            if let hover, hover != selected {
                lens.fill(look.dark ? Color.white.opacity(0.07) : .black.opacity(0.05))
                    .frame(width: width, height: SidebarMetrics.row)
                    .offset(y: frames[hover].minY)
                    .transition(.opacity)
            }
            // The choice: a lens in the accent that glides from row to row.
            lens.fill(look.accent.opacity(look.dark ? 0.30 : 0.20))
                .overlay(Rim(shape: lens, strength: look.dark ? 0.7 : 0.9, isMoving: true))
                .overlay { FocusHalo(shape: lens, isOn: isFocused) }
                .frame(width: width, height: SidebarMetrics.row)
                .scaleEffect(pressed == selected ? 0.98 : 1)
                .offset(y: frames[selected].minY)
                .animation(look.lensLead, value: selected)
            ForEach(all.indices, id: \.self) { index in
                row(all[index], isSelected: index == selected, isHovered: hover == index)
                    .frame(width: width, height: SidebarMetrics.row, alignment: .leading)
                    .offset(y: frames[index].minY)
                    .scaleEffect(pressed == index && index != selected ? 0.98 : 1)
            }
            PointerSurface(
                voice: ControlVoice(role: .tabGroup, label: L10n.text(.sidebarSections), value: nav.section.title),
                choices: all.indices.map { VoiceChoice(label: all[$0].title, isSelected: $0 == selected, frame: frames[$0]) },
                onDown: { press in pressed = frames.firstIndex { $0.contains(press.point) } },
                onDrag: { press in
                    let over = frames.firstIndex { $0.contains(press.point) }
                    if over != hover { hover = over }
                    if let down = pressed, !frames[down].insetBy(dx: -6, dy: -6).contains(press.point) { pressed = nil }
                },
                onUp: { _ in
                    if let down = pressed { select(all[down]) }
                    pressed = nil
                },
                onHover: { point in
                    let over = point.flatMap { p in frames.firstIndex { $0.contains(p) } }
                    if over != hover { withAnimation(look.fade) { hover = over } }
                },
                onKey: { event in
                    switch event.keyCode {
                    case 125: if selected + 1 < all.count { select(all[selected + 1]) }
                    case 126: if selected > 0 { select(all[selected - 1]) }
                    case 115: select(all[0]) // Home
                    case 119: select(all[all.count - 1]) // End
                    default: return false
                    }
                    return true
                },
                onFocus: { isFocused = $0 },
                onChoose: { select(all[$0]) }
            )
        }
        .frame(width: width, height: frames.last.map(\.maxY) ?? 0, alignment: .topLeading)
        .animation(look.spring(0.2, 0.6), value: pressed)
    }

    private func row(_ section: SettingsWindowSection, isSelected: Bool, isHovered: Bool) -> some View {
        HStack(spacing: 9) {
            SidebarTile(section: section)
            Text(section.title)
                .font(.system(size: SidebarMetrics.textSize, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected || isHovered ? look.label : look.label2)
                // A name longer than the room gets a little smaller before it would take an ellipsis
                // (`SettingsWindowTests.everySidebarNameFits`).
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 8)
        .accessibilityHidden(true)
    }
}

/// A section's symbol on a small tile of its own colour in the system's appearance, as System Settings has them.
struct SidebarTile: View {
    @Environment(\.look) private var look
    var section: SettingsWindowSection

    var body: some View {
        let hex = section.tile(dark: look.dark)
        let shape = RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        shape.fill(Color(hex: hex).gradient)
            .overlay(shape.strokeBorder(.white.opacity(look.increasedContrast ? 0.5 : 0.18), lineWidth: 0.5))
            .overlay(
                Image(systemName: section.symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Self.isLight(hex) ? Color.black.opacity(0.78) : .white)
            )
            .frame(width: SidebarMetrics.tile, height: SidebarMetrics.tile)
            .shadow(color: .black.opacity(look.dark ? 0.3 : 0.12), radius: 1.5, y: 0.5)
    }

    /// Light enough that a white symbol would not read on it.
    static func isLight(_ hex: UInt32) -> Bool {
        let r = Double((hex >> 16) & 0xFF) / 255, g = Double((hex >> 8) & 0xFF) / 255, b = Double(hex & 0xFF) / 255
        return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.6
    }
}
