import Core
import SwiftUI

/// General, from the kit's controls only: Appearance, Privacy and Thumbnails on the left,
/// Quick Look on the right from 520 pt, one column below that, and the footer across. Each
/// switch says what it does in a line or two; the longer explanation is its help (VoiceOver and the tooltip), so that the
/// section stands whole at 820 × 600 (`generalFitsTheFirstSize`).
struct GeneralSection: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var maintenance: QuickLookMaintenance
    var width: CGFloat
    /// What the prominent button opens (System Settings › General › Login Items & Extensions;
    /// `SettingsWindowModels.openExtensionsSettings`).
    var openSystemSettings: @MainActor () -> Void = { SystemSettingsLink.openQuickLookExtensions() }
    @Environment(\.look) private var look

    /// Between the two columns.
    static let gap: CGFloat = 24
    /// Between groups in a column.
    static let groupGap: CGFloat = 24
    /// The code font size: whole points, 12 (the default) holds the thumb a little.
    static let fontScale = SliderScale(SettingsStore.fontSizeRange, step: 1, magnets: [SharedSettings().codeFontSize])

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            if width >= SettingsWindowMetrics.twoColumns {
                let half = ((width - Self.gap) / 2).rounded(.down)
                HStack(alignment: .firstControl, spacing: Self.gap) {
                    VStack(alignment: .leading, spacing: Self.groupGap) {
                        appearance
                        privacy
                        thumbnails
                    }
                    .frame(width: half, alignment: .topLeading)
                    .environment(\.readingGroup, .leftColumn)
                    quickLook
                        .frame(width: half, alignment: .topLeading)
                        .environment(\.readingGroup, .rightColumn)
                }
            } else {
                VStack(alignment: .leading, spacing: Self.groupGap) {
                    appearance
                    quickLook
                    privacy
                    thumbnails
                }
            }
            footer.environment(\.readingGroup, .below)
        }
        .frame(width: width, alignment: .topLeading)
        .onAppear { Task { await maintenance.checkHydra() } }
    }

    // MARK: groups

    private var appearance: some View {
        group(L10n.text(.appearanceHeader)) {
            VStack(alignment: .leading, spacing: 0) {
                label(L10n.text(.themeLabel))
                LensSegments(title: L10n.text(.themeLabel), choices: SharedSettings.Theme.allCases.map { ($0, Self.themeName($0)) },
                             selection: store.settings.theme, help: L10n.text(.themeFootnote)) { theme in store.update { $0.theme = theme } }
            }
            StackedSliderRow(title: L10n.text(.fontSizeLabel), value: store.settings.codeFontSize, scale: Self.fontScale,
                             defaultValue: SharedSettings().codeFontSize, format: Self.points) { size, _ in
                store.update { $0.codeFontSize = SettingsStore.clampFontSize(size) }
            }
            GlassToggle(title: L10n.text(.lineNumbers), isOn: store.settings.showLineNumbers) { on in store.update { $0.showLineNumbers = on } }
        }
        .alignmentGuide(.firstControl) { $0[.top] }
    }

    private var privacy: some View {
        group(L10n.text(.privacyHeader)) {
            GlassToggle(title: L10n.text(.maskEnv), detail: L10n.text(.maskEnvDetail), help: L10n.text(.maskEnvFootnote),
                        isOn: store.settings.maskEnvValues) { on in
                store.update { $0.maskEnvValues = on }
            }
        }
    }

    private var thumbnails: some View {
        group(L10n.text(.kindThumbnail)) {
            GlassToggle(title: L10n.text(.plainThumbnails), help: L10n.text(.thumbnailCacheFootnote), isOn: store.settings.plainThumbnailsEnabled) { on in
                store.update { $0.plainThumbnailsEnabled = on }
            }
        }
    }

    /// Dikiz's extensions, top to bottom: the pane's one prominent action (they are switched on and off in System Settings);
    /// what every preview of theirs shows at its bottom, the Dikiz bar (RenderKit `PreviewFooter`); the refresh with its one
    /// status line; and the 3D takeover switch with its state and what it did. One group, not two: with the bar's switch, a
    /// second caption would make the section scroll at 820 × 600 in the pseudo language once the takeover has spoken
    /// (`generalFitsTheFirstSize`), and the left column has no room for the switch either.
    private var quickLook: some View {
        group(L10n.text(.quickLookHeader)) {
            // The name of System Settings' pane is long in some languages: two lines rather than an ellipsis.
            GlassButton(title: L10n.text(.openSystemSettings), symbol: "puzzlepiece.extension", prominent: true, showsTitle: true,
                        help: L10n.text(.extensionsFootnote), lines: 2) {
                openSystemSettings()
            }
            GlassToggle(title: L10n.text(.previewFooter), help: L10n.text(.previewFooterFootnote), isOn: store.settings.showPreviewFooter) { on in
                store.update { $0.showPreviewFooter = on }
            }
            VStack(alignment: .leading, spacing: 8) {
                sentence(maintenance.refreshStatusLine())
                HStack(spacing: 10) {
                    GlassButton(title: L10n.text(.refreshQuickLook), symbol: "arrow.clockwise", isEnabled: maintenance.isLive && !maintenance.isRefreshing,
                                showsTitle: true, help: L10n.text(.refreshFootnote)) {
                        Task { await maintenance.refreshNow() }
                    }
                    if maintenance.isRefreshing { BusyMark().accessibilityHidden(true) }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                GlassToggle(title: L10n.text(.hydraToggle), detail: L10n.text(.hydraDetail), help: L10n.text(.hydraFootnote),
                            isEnabled: maintenance.isLive && !maintenance.hydraBusy && maintenance.hydraState != .missing,
                            isOn: maintenance.hydraWanted) { on in
                    Task { await maintenance.setHydraTakeover(on) }
                }
                if let line = maintenance.hydraStateLine { sentence(line) }
                if let note = maintenance.hydraNoteLine {
                    sentence(note, warns: maintenance.hydraNoteIsProblem)
                }
            }
        }
        .alignmentGuide(.firstControl) { $0[.top] }
    }

    /// Across under the columns, one line: that the app need not stay open (where the settings live is its help), or that
    /// they cannot be saved; Restore Defaults at its end.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(look.hairline).frame(height: 0.5)
            HStack(alignment: .center, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: store.isAppGroupAvailable ? "checkmark.circle" : "exclamationmark.triangle").accessibilityHidden(true)
                    Text(L10n.text(store.isAppGroupAvailable ? .appNeedNotRun : .storageUnavailable)).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 12))
                .foregroundStyle(store.isAppGroupAvailable ? look.label2 : look.warning)
                .help(L10n.text(store.isAppGroupAvailable ? .storageShared : .storageUnavailable))
                .tellsWhere(L10n.text(store.isAppGroupAvailable ? .appNeedNotRun : .storageUnavailable))
                Spacer(minLength: 0)
                GlassButton(title: L10n.text(.restoreDefaults), symbol: "arrow.uturn.backward", showsTitle: true) { store.resetToDefaults() }
                    .fixedSize()
            }
        }
    }

    // MARK: pieces

    private func group(_ caption: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Caption(text: caption)
            content()
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(look.label).lineLimit(1).minimumScaleFactor(0.8).fitsWhole(text, size: 13, minimumScale: 0.8)
            .frame(height: 26, alignment: .leading)
            .accessibilityHidden(true)
    }

    /// A sentence the user reads: the second tier, wrapping.
    private func sentence(_ text: String, warns: Bool = false) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(warns ? look.warning : look.label2).fixedSize(horizontal: false, vertical: true)
            .tellsWhere(text)
    }


    static func points(_ size: Double) -> String { L10n.format(.fontSizeValue, Readout.plain(size)) }

    static func themeName(_ theme: SharedSettings.Theme) -> String {
        switch theme {
        case .system: L10n.text(.themeSystem)
        case .light: L10n.text(.themeLight)
        case .dark: L10n.text(.themeDark)
        }
    }
}
