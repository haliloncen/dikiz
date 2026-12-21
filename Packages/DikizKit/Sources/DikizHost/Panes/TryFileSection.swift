import AppKit
import Core
import RenderKit
import SwiftUI
import UniformTypeIdentifiers

/// Try a File, from the kit's controls only. The pane is filled, not scrolled (`.fill`):
/// the actions in a row at its top, then the opaque stage that hosts the live preview, the thumbnail tiles beside it (under
/// it in a narrow pane), what Finder would really do, and the details. The stage takes the height that is left. The file's
/// name stands in the title strip. With no file the stage is a well that takes drops, with the pane's one tinted action.
struct TryFileSection: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var model: TryFileModel
    var width: CGFloat
    var height: CGFloat
    @Environment(\.look) private var look
    /// The info grid; closed, so that the stage gets the height (the hosted preview is the showcase).
    @State private var showsDetails = false
    @State private var targeted = false
    @State private var anchor = PaneAnchor()

    static let stageShape = RoundedRectangle(cornerRadius: DikizStyle.Radius.stage, style: .continuous)
    static let tileShape = RoundedRectangle(cornerRadius: DikizStyle.Radius.thumbnailTile, style: .continuous)
    static let cardShape = RoundedRectangle(cornerRadius: DikizStyle.Radius.box, style: .continuous)
    /// The thumbnail column beside the stage, from a pane of `besideFrom` on; under it, a row.
    static let columnWidth: CGFloat = 220
    static let besideFrom: CGFloat = 600
    /// Between the pane's blocks.
    static let gap: CGFloat = 10
    /// The stage keeps at least this much height in the smallest window (660 × 460).
    static let stageLeast: CGFloat = 100
    /// The big thumbnail's tile in the row under a narrow stage.
    static let rowTile: CGFloat = 104
    /// Where the tests find the stage and the thumbnails (`tellsWhere`).
    static let stageKey = "tryFile.stage"
    static let thumbnailsKey = "tryFile.thumbnails"

    private var beside: Bool { width >= Self.besideFrom }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            actions.layoutPriority(2)
            if let plan = model.plan {
                if beside {
                    HStack(alignment: .top, spacing: Self.gap + 2) {
                        stage.frame(maxWidth: .infinity, maxHeight: .infinity)
                        thumbnailColumn.frame(width: Self.columnWidth)
                    }
                    .frame(minHeight: Self.columnLeast, maxHeight: .infinity, alignment: .top)
                } else {
                    stage.frame(maxWidth: .infinity, minHeight: Self.stageLeast, maxHeight: .infinity)
                    thumbnailRow.layoutPriority(2)
                }
                notes(plan).layoutPriority(2)
                detailsLine(plan).layoutPriority(2)
                if showsDetails {
                    // Sized before the stage, as tall as it needs; in a short window it scrolls rather than push the
                    // stage under its least height.
                    infoCard(plan).layoutPriority(1)
                }
            } else {
                emptyStage.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .background { PaneAnchorView(anchor: anchor) }
        .paneSubtitle(model.plan?.url.lastPathComponent)
        // Settings are edited in other sections, so a change usually waits until this one is shown again.
        .onAppear { model.refresh(settings: store.settings) }
        .onChange(of: store.settings) { _, s in model.refresh(settings: s) }
        .onChange(of: model.appearance) { _, _ in model.refresh(settings: store.settings) }
        .onChange(of: model.ignoreSwitches) { _, _ in model.refresh(settings: store.settings) }
    }

    // MARK: actions

    /// Choose File… (once a file is shown: before it, the empty stage has the tinted one), Render Again, the preview's
    /// appearance and the family switch override. The switch stands at the row's end when it fits there, else on a line
    /// of its own under it (`ActionFit`).
    private var actions: some View {
        let fit = ActionFit(hasFile: model.plan != nil, width: width)
        let toggle = GlassToggle(title: L10n.text(.ignoreSwitches), isOn: model.ignoreSwitches) { model.ignoreSwitches = $0 }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if model.plan != nil {
                    // Sized before the spacer: the row's words are never cut while the row fits (`ActionFit`).
                    GlassButton(title: L10n.text(.chooseFile), showsTitle: true) { choose() }
                        .layoutPriority(1)
                }
                GlassButton(title: L10n.text(.renderAgain), symbol: "arrow.clockwise", isEnabled: model.plan != nil) {
                    Task { await model.render(settings: store.settings) }
                }
                // Only the hosted preview follows this choice; the window keeps the system's appearance.
                LensSegments(title: L10n.text(.previewAppearance), choices: TryFileModel.Appearance.allCases.map { ($0, Self.appearanceName($0)) },
                             selection: model.appearance, height: 30) { model.appearance = $0 }
                    .frame(width: fit.segments)
                if fit.oneLine {
                    Spacer(minLength: ActionFit.toggleGap)
                    toggle.fixedSize(horizontal: true, vertical: false)
                }
            }
            if !fit.oneLine { toggle }
        }
    }

    /// How the action row fits the pane: the segments' width (their labels' own, less in a narrow pane) and whether the
    /// switch fits on the row.
    struct ActionFit {
        static let toggleGap: CGFloat = 16
        var segments: CGFloat
        var oneLine: Bool

        @MainActor init(hasFile: Bool, width: CGFloat) {
            let labels = SegmentFit.measure(TryFileModel.Appearance.allCases.map(TryFileSection.appearanceName), size: 12.5)
            let ideal = ceil(labels.reduce(0, +) + CGFloat(labels.count) * 22 + 2 * SegmentFit.inset)
            // Choose File… is words in a capsule (13 pt each side); Render Again a 30 pt circle.
            let choose = hasFile ? ceil(SegmentFit.measure([L10n.text(.chooseFile)], size: 12.5)[0]) + 26 + 8 : 0
            let lead = choose + 30 + 8
            segments = max(120, min(ideal, width - lead))
            // The switch's words, 12 pt, and the switch (`GlassToggle`).
            let toggle = ceil(SegmentFit.measure([L10n.text(.ignoreSwitches)], size: 13, weight: .regular)[0]) + 12 + 48
            // The row's spacing stands on either side of the spacer too.
            oneLine = lead + segments + 8 + Self.toggleGap + 8 + toggle <= width
        }
    }

    static func appearanceName(_ appearance: TryFileModel.Appearance) -> String {
        switch appearance {
        case .fromSettings: L10n.text(.appearanceFromSettings)
        case .light: L10n.text(.themeLight)
        case .dark: L10n.text(.themeDark)
        }
    }

    // MARK: the stage

    /// Opaque, like the file itself, never glass: the hosted preview with its floating cluster. Light or dark as the
    /// preview is drawn (the appearance chosen above, else the theme from General, else the window's).
    private var stage: some View {
        ZStack {
            Rectangle().fill(stageDark ? Color(hex: 0x1E1E1E) : .white)
            switch model.preview {
            case .idle:
                EmptyView()
            case .rendering:
                HStack(spacing: 8) {
                    BusyMark(color: stageQuiet).accessibilityHidden(true)
                    Text(L10n.text(.rendering)).font(.system(size: 12.5))
                }
                .foregroundStyle(stageQuiet)
            case let .shown(view):
                StagePreview(content: view, appearance: model.appearance.nsAppearance)
            case .disabled:
                stageNote(L10n.text(.familyOff), symbol: "nosign")
            case let .failed(why):
                stageNote(L10n.format(.declined, why) + "\n" + L10n.text(.genericPreviewNote), symbol: "exclamationmark.triangle")
            }
        }
        .clipShape(Self.stageShape)
        .overlay(Self.stageShape.strokeBorder(look.hairline, lineWidth: look.increasedContrast ? 1 : 0.5))
        .overlay { if targeted { Self.stageShape.strokeBorder(look.accent, lineWidth: 2).allowsHitTesting(false) } }
        .tellsWhere(Self.stageKey)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            SettingsWindowRoot.fileURLs(providers) { urls in openDropped(urls) }
        }
    }

    private var stageDark: Bool {
        switch model.appearance {
        case .light: false
        case .dark: true
        case .fromSettings:
            switch store.settings.theme {
            case .light: false
            case .dark: true
            case .system: look.dark
            }
        }
    }

    private var stageQuiet: Color { stageDark ? .white.opacity(0.66) : .black.opacity(0.6) }

    private func stageNote(_ text: String, symbol: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 20, weight: .medium))
            Text(text).font(.system(size: 12.5)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(stageQuiet)
        .padding(20)
    }

    // MARK: thumbnails

    /// Beside the stage: the 256 px thumbnail in its tile, the small sizes in theirs, the badge.
    private var thumbnailColumn: some View {
        VStack(spacing: 8) {
            bigTile.frame(maxWidth: .infinity, minHeight: 96, maxHeight: Self.columnWidth)
            if case let .shown(image, badge) = model.thumbnail {
                smallTiles(image).frame(maxWidth: .infinity)
                if let badge { badgeLine(badge) }
            }
        }
        .tellsWhere(Self.thumbnailsKey)
    }

    /// The column's least height: a big tile that still shows the thumbnail, the small tiles and the badge.
    static let columnLeast: CGFloat = 96 + 8 + 84 + 8 + 16

    /// Under a narrow stage: the same tiles in a row.
    private var thumbnailRow: some View {
        HStack(alignment: .top, spacing: Self.gap + 2) {
            bigTile.frame(width: Self.rowTile, height: Self.rowTile)
            if case let .shown(image, badge) = model.thumbnail {
                VStack(alignment: .leading, spacing: 4) {
                    smallTiles(image)
                    if let badge { badgeLine(badge) }
                }
            }
            Spacer(minLength: 0)
        }
        .tellsWhere(Self.thumbnailsKey)
    }

    /// Thumbnail tiles are slots: wells in the wash, so a white thumbnail reads as white.
    private var bigTile: some View {
        ZStack {
            Well(shape: Self.tileShape)
            switch model.thumbnail {
            case .idle:
                EmptyView()
            case .rendering:
                BusyMark().accessibilityHidden(true)
            case let .shown(image, _):
                thumb(image).padding(beside ? 15 : 10)
            case .none:
                tileNote(L10n.text(.noThumbnail), symbol: "doc")
            case .disabled:
                tileNote(L10n.text(.familyOff), symbol: "nosign")
            case let .failed(why):
                tileNote(L10n.format(.declined, why) + "\n" + L10n.text(.noThumbnail), symbol: "exclamationmark.triangle")
            }
        }
    }

    /// 64, 32 and 16 pt, as Finder's icon sizes show it.
    private func smallTiles(_ image: NSImage) -> some View {
        HStack(alignment: .bottom, spacing: 16) {
            thumb(image).frame(width: 64, height: 64)
            thumb(image).frame(width: 32, height: 32)
            thumb(image).frame(width: 16, height: 16)
        }
        .padding(10)
        .background { Well(shape: Self.tileShape) }
        .accessibilityHidden(true)
    }

    private func badgeLine(_ badge: String) -> some View {
        Text(L10n.format(.badge, badge)).font(.system(size: 11.5)).foregroundStyle(look.label2).lineLimit(1)
    }

    private func thumb(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
            .accessibilityLabel(L10n.text(.kindThumbnail))
    }

    private func tileNote(_ text: String, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
            Text(text).font(.system(size: 11)).multilineTextAlignment(.center).minimumScaleFactor(0.8)
        }
        .foregroundStyle(look.label2)
        .padding(10)
    }

    // MARK: notes and details

    /// What Finder would really do with this file, where it differs from the render here. Always shown: it explains the
    /// picture.
    @ViewBuilder
    private func notes(_ plan: RenderPlan) -> some View {
        let lines = Self.notes(plan, openedCount: model.openedCount)
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                        Text(line).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(look.warning)
                    .tellsWhere(line)
                }
            }
        }
    }

    static func notes(_ plan: RenderPlan, openedCount: Int) -> [String] {
        var lines: [String] = []
        switch plan.previewReach {
        case .dikiz: break
        case .appleKeeps: lines.append(L10n.format(.previewAppleKeeps, plan.preview.rawValue))
        case .notSent: lines.append(L10n.format(.previewNotSent, plan.preview.rawValue))
        }
        if plan.thumbnail != nil, !plan.thumbnailReachable { lines.append(L10n.text(.thumbnailNotAsked)) }
        if openedCount > 1 { lines.append(L10n.format(.openedOneOfMany, openedCount)) }
        return lines
    }

    /// "Details" that opens the info grid, the kind and the size as tags, the timings (in the warning colour when over
    /// budget). The timings go under the tags when the line has no room for them.
    private func detailsLine(_ plan: RenderPlan) -> some View {
        let tags = HStack(spacing: 6) {
            DisclosureCapsule(title: L10n.text(.infoDetails), voiceLabel: L10n.format(.detailsOf, plan.url.lastPathComponent), isOpen: showsDetails) {
                withAnimation(look.fade) { showsDetails.toggle() }
            }
            if let family = plan.family { TagCapsule(title: L10n.familyTitle(family), tone: .accent) }
            if let size = plan.fileSize, !plan.isDirectory { TagCapsule(title: ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
        }
        return Group {
            if Self.timingsFit(plan, previewMs: model.previewMs, thumbnailMs: model.thumbnailMs, width: width) {
                HStack(spacing: 6) {
                    tags
                    Spacer(minLength: 12)
                    timings(budgets: false)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    tags
                    HStack(spacing: 12) { timings(budgets: false) }
                }
            }
        }
    }

    /// The details line has room for the tags and the timings side by side.
    @MainActor static func timingsFit(_ plan: RenderPlan, previewMs: Int?, thumbnailMs: Int?, width: CGFloat) -> Bool {
        var tags = ceil(SegmentFit.measure([L10n.text(.infoDetails)], size: 11)[0]) + 20 + 5 + 8
        var words: [String] = []
        if let family = plan.family { words.append(L10n.familyTitle(family)) }
        if let size = plan.fileSize, !plan.isDirectory { words.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
        tags += SegmentFit.measure(words, size: 10.5, weight: .semibold).reduce(0) { $0 + ceil($1) + 14 + 6 }
        let times = [previewMs.map { L10n.format(.firstContentMs, $0) }, thumbnailMs.map { L10n.format(.thumbnailMs, $0) }].compactMap { $0 }
        let timing = SegmentFit.measure(times, size: 11, weight: .regular).reduce(0) { $0 + ceil($1) + 16 + 12 }
        return tags + 12 + timing <= width
    }

    @ViewBuilder
    private func timings(budgets: Bool) -> some View {
        if let ms = model.previewMs {
            TimingLine(text: L10n.format(.firstContentMs, ms), ms: ms, budgetMs: Int(Limits.previewFirstContentBudget * 1000), budgets: budgets)
        }
        if let ms = model.thumbnailMs {
            TimingLine(text: L10n.format(.thumbnailMs, ms), ms: ms, budgetMs: Int(Limits.thumbnailBudget * 1000), budgets: budgets)
        }
    }

    /// The info grid in a well: keys in the second tier, values monospaced and selectable.
    private func infoCard(_ plan: RenderPlan) -> some View {
        let grid = Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
            infoRow(.infoFile, plan.url.lastPathComponent)
            infoRow(.infoSize, plan.isDirectory ? "-" : plan.fileSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "-")
            infoRow(.infoType, plan.contentType ?? "-")
            infoRow(.infoEntry, plan.entryID.map { "\($0) · \(plan.entryName ?? "")" } ?? L10n.text(.none))
            infoRow(.infoPreviewAppex, plan.preview.rawValue)
            infoRow(.infoThumbnailAppex, plan.thumbnail?.rawValue ?? L10n.text(.none))
            if model.previewMs != nil || model.thumbnailMs != nil {
                GridRow(alignment: .firstTextBaseline) {
                    infoKey(.infoTiming)
                    VStack(alignment: .leading, spacing: 3) { timings(budgets: true) }
                }
            }
        }
        .textSelection(.enabled)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        return ViewThatFits(in: .vertical) {
            grid
            ScrollView(.vertical) { grid }.scrollIndicators(.automatic)
        }
        .background { Well(shape: Self.cardShape) }
        .transition(.opacity)
    }

    private func infoKey(_ key: Str) -> some View {
        Text(L10n.text(key)).font(.system(size: 11.5)).foregroundStyle(look.label2).gridColumnAlignment(.trailing)
    }

    private func infoRow(_ key: Str, _ value: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            infoKey(key)
            Text(value).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(look.label).lineLimit(1).truncationMode(.middle)
        }
    }

    // MARK: no file yet

    /// A quiet well that takes drops, with the pane's one tinted action; tinted while a file hovers over it.
    private var emptyStage: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.viewfinder").font(.system(size: 40, weight: .light)).foregroundStyle(look.label2)
                .accessibilityHidden(true)
            Text(L10n.text(.dropHere)).font(.system(size: 15, weight: .semibold)).foregroundStyle(look.label)
                .tellsWhere(L10n.text(.dropHere))
            Text(L10n.text(.tryExplain)).font(.system(size: 12.5)).foregroundStyle(look.label2)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 380)
            GlassButton(title: L10n.text(.chooseFile), prominent: true, showsTitle: true) { choose() }
                .padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Well(shape: Self.stageShape) }
        .background { if targeted { Self.stageShape.fill(look.accent.opacity(0.10)) } }
        .overlay { if targeted { Self.stageShape.strokeBorder(look.accent, lineWidth: 2).allowsHitTesting(false) } }
        .tellsWhere(Self.stageKey)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            SettingsWindowRoot.fileURLs(providers) { urls in openDropped(urls) }
        }
    }

    // MARK: doors

    /// The open panel as a sheet on this window (`TryFileModel.openPanel`).
    private func choose() {
        let model = model, store = store
        model.openPanel(anchor.window) { url in
            Task { await model.load(url, settings: store.settings) }
        }
    }

    /// A drop on the stage goes through the window's own file door (as a drop anywhere on the window does), so Try a File
    /// counts the files as Finder's would be counted. Without a window around it (a test's bare view) it loads here.
    private func openDropped(_ urls: [URL]) {
        if let door = anchor.settingsView?.onOpenFiles { return door(urls) }
        guard let first = urls.first else { return }
        let model = model, store = store
        Task { await model.load(first, settings: store.settings, openedCount: urls.count) }
    }
}

/// A timing: second tier, in the warning colour with a triangle when over budget; with its budget in the info grid.
private struct TimingLine: View {
    @Environment(\.look) private var look
    var text: String
    var ms: Int
    var budgetMs: Int
    var budgets: Bool

    var body: some View {
        let over = ms > budgetMs
        HStack(spacing: 4) {
            Image(systemName: over ? "exclamationmark.triangle" : "checkmark.circle")
            Text(budgets ? text + " · " + L10n.format(.budgetMs, budgetMs) + (over ? " · " + L10n.text(.overBudget) : "") : text)
                .lineLimit(1)
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(over ? look.warning : look.label2)
    }
}

/// Where the section stands in AppKit: its window (the open panel's sheet) and the settings view around it (the file
/// door). Set by `PaneAnchorView`, read when a button is pressed or a file is dropped.
@MainActor
final class PaneAnchor {
    weak var view: NSView?

    var window: NSWindow? { view?.window }

    var settingsView: SettingsWindowView? {
        var next = view?.superview
        while let view = next, !(view is SettingsWindowView) { next = view.superview }
        return next as? SettingsWindowView
    }
}

private struct PaneAnchorView: NSViewRepresentable {
    let anchor: PaneAnchor

    func makeNSView(context _: Context) -> AnchorView {
        let view = AnchorView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: AnchorView, context _: Context) { anchor.view = view }

    /// Takes no clicks and says nothing to VoiceOver.
    final class AnchorView: NSView {
        override func hitTest(_: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
    }
}

/// The hosted preview on the stage (`PreviewContainerView`, which keeps the preview from taking drops), as one of the
/// window's Tab stops: Tab enters the preview's first view that takes the keyboard (a text view, a web view), and Tab
/// that the preview does not use goes on in the window's reading order.
private struct StagePreview: NSViewRepresentable {
    let content: NSView
    let appearance: NSAppearance?

    func makeNSView(context _: Context) -> StagePreviewView { StagePreviewView() }

    func updateNSView(_ view: StagePreviewView, context: Context) {
        view.readingGroup = context.environment.readingGroup
        view.container.appearance = appearance
        view.container.show(content)
    }
}

final class StagePreviewView: NSView, SettingsKeyBlock {
    let container = PreviewContainerView(frame: .zero)
    var readingGroup = ReadingGroup.pane

    init() {
        super.init(frame: .zero)
        container.autoresizingMask = [.width, .height]
        addSubview(container)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if container.frame != bounds { container.frame = bounds }
    }

    override func isAccessibilityElement() -> Bool { false }

    var keyViews: [NSView] { Self.firstKeyView(in: container).map { [$0] } ?? [] }

    /// The first view, depth first, that the keyboard can go to.
    static func firstKeyView(in view: NSView) -> NSView? {
        for sub in view.subviews where !sub.isHidden {
            if sub.canBecomeKeyView { return sub }
            if let inner = firstKeyView(in: sub) { return inner }
        }
        return nil
    }

    /// Tab (or Shift-Tab) that the preview had no use for: the window's next (or previous) stop.
    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 48, event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
              let current = window?.firstResponder as? NSView, let host = enclosingHost else { return super.keyDown(with: event) }
        host.moveFocus(from: keyViews.first ?? current, backwards: event.modifierFlags.contains(.shift))
    }

    private var enclosingHost: (any SettingsControlHost)? {
        var view: NSView? = superview
        while let next = view, !(next is any SettingsControlHost) { view = next.superview }
        return view as? any SettingsControlHost
    }
}
