// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Window/SettingsWindowView.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: Dikiz's models and sections; ⌘1–5, ⌘F; Esc never closes the window (escapeCloses); no maximum
// size and per-section columns; the system accent and subtitle in WindowState; no transfer, account cards or page colours.
import AppKit
import Combine
import Observation
import SwiftUI

/// Sizes of the settings window.
public enum SettingsWindowMetrics {
    /// What it opens at the first time; afterwards at the size it was left at.
    public static let defaultSize = CGSize(width: 820, height: 600)
    /// The sidebar whole, and a pane in which General still stands in one column.
    public static let minimumSize = CGSize(width: 660, height: 460)
    // No maximum: the work panes (Try a File, Diagnostics) use the room; the setting panes centre their column.

    /// The sidebar's glass card and its margin to the window's edges.
    static let sidebar: CGFloat = 214
    static let inset: CGFloat = 8
    /// The title bar's strip: the window's buttons over the sidebar, the section's name over the pane.
    static let titleBar: CGFloat = 52
    /// Under the strip: the title's baseline room.
    static let titleGap: CGFloat = 6
    /// Between the strip and the page's first line.
    static let pageTop: CGFloat = 10
    static let panePadding: CGFloat = 28
    /// The page fades out over this much at its top and bottom edges.
    static let fade: CGFloat = 12
    /// The setting panes' widest column; a pane wider than this centres it.
    static let widestColumn: CGFloat = 780
    /// From this content width General puts two columns side by side.
    static let twoColumns: CGFloat = 520

    /// The pane's content width in a window of this width, for a section (`SettingsWindowSection.widestColumn`).
    static func contentWidth(window width: CGFloat, section: SettingsWindowSection = .general) -> CGFloat {
        min(section.widestColumn, width - sidebar - 2 * panePadding)
    }

    /// Where the pane's room begins: the sidebar's glass card ends `inset` before its strip does.
    static var paneLeading: CGFloat { sidebar - inset }

    /// The left edge of the pane's column in a window of this width, from the window's left edge: centred between the
    /// sidebar card's edge and the window's, as much air on either side.
    static func columnLeft(window width: CGFloat, section: SettingsWindowSection = .general) -> CGFloat {
        ((paneLeading + width - contentWidth(window: width, section: section)) / 2).rounded(.down)
    }

    /// The column's left edge from the pane's (`paneLeading`). The title and the page stand there, whatever the scroll
    /// view's clip has: with a mouse (or "Show scroll bars: Always") the page's scroller is a legacy one, which takes its
    /// width (17 pt) from the clip while the page scrolls. It stands in the column's right margin, never narrower than
    /// 28 pt, so the column never moves for it.
    static func columnInset(window width: CGFloat, section: SettingsWindowSection = .general) -> CGFloat {
        columnLeft(window: width, section: section) - paneLeading
    }

    /// The height a `.fill` section gets in a window of this height: from under the title (and `pageTop`) to the
    /// window's lower inset.
    static func fillHeight(window height: CGFloat) -> CGFloat { max(0, height - titleBar - titleGap - pageTop - inset) }

    /// The pane's top fade after the page has scrolled by `offset`: none at rest, so the first caption is never dimmed;
    /// the whole fade from `fade` points on.
    static func topFade(scrolledBy offset: CGFloat) -> CGFloat { min(fade, max(0, offset.rounded())) }
}

/// What the AppKit side and the SwiftUI side of the window share, beside the controls' own state.
@MainActor
@Observable
final class WindowState {
    var section = SettingsWindowSection.general {
        // `@Observable` tells observers in `willSet`; told again once the value is in.
        didSet {
            guard section != oldValue else { return }
            _$observationRegistrar.withMutation(of: self, keyPath: \.section) {}
            onSection?(section, !isProgrammatic)
        }
    }

    /// The pane's content is taller than the pane: vertical wheel turns belong to the page.
    var paneScrolls = false
    /// The system's appearance as the window has it (`effectiveAppearance`).
    var dark = true
    /// The user's accent colour in that appearance, sRGB (`Look.systemAccent`).
    var accent = Look.blue
    /// After the section's name in the title strip: Try a File's file name (`paneSubtitle`).
    var subtitle: String?
    /// A file hovers over the window (`DropRim`).
    var isDropTarget = false
    /// The section changed; `chosen` when the user chose it (the sidebar, ⌘1–5), not when a door opened the window on a
    /// section.
    @ObservationIgnored var onSection: ((SettingsWindowSection, _ chosen: Bool) -> Void)?
    /// While the app sets the section (`SettingsWindowView.section`).
    @ObservationIgnored var isProgrammatic = false
    /// Files dropped on the window: the link opens them in Try a File.
    @ObservationIgnored var openFiles: (([URL]) -> Void)?
    /// How tall the shown section's page is, scrolling or not (tests).
    @ObservationIgnored var pageHeight: CGFloat = 0
    /// Tests only: a page of their own in place of the section's (the pop-up tests' made-up list).
    var testPage: ((CGFloat) -> AnyView)?
}

/// The models the window shows. The app's are `SettingsWindowLink`'s; tests and pictures make their own (in-memory
/// settings, `QuickLookMaintenance.inert()`).
@MainActor
public struct SettingsWindowModels {
    public var store: SettingsStore
    public var maintenance: QuickLookMaintenance
    public var tryModel: TryFileModel
    public var diagnostics: DiagnosticsModel
    public var notices: NoticesFile?
    /// General's prominent button: System Settings › General › Login Items & Extensions. Tests record it instead.
    public var openExtensionsSettings: @MainActor () -> Void = { SystemSettingsLink.openQuickLookExtensions() }
    /// The updater's state (About's Updates group); nil: an updater that never runs.
    public var updates: UpdatesModel

    public init(store: SettingsStore, maintenance: QuickLookMaintenance, tryModel: TryFileModel, diagnostics: DiagnosticsModel, notices: NoticesFile?,
                updates: UpdatesModel? = nil) {
        self.store = store
        self.maintenance = maintenance
        self.tryModel = tryModel
        self.diagnostics = diagnostics
        self.notices = notices
        // Reason for the log.
        self.updates = updates ?? .off("no updater given")
    }

    /// Nothing of the user's: settings in memory, no tools run, no App Group, Diagnostics with `scanner` (by default no
    /// extension installed: pluginkit is not asked) and `oracle`. The updater is a `FakeUpdater` that has not checked yet
    /// (About shows its Updates group as a release build does; nothing goes out).
    public static func inMemory(diagnostics scanner: (@Sendable () -> ExtensionInventory)? = nil, oracle: TypeOracle = .system,
                                notices: NoticesFile? = nil, updates: UpdatesModel? = nil) -> Self {
        SettingsWindowModels(store: SettingsStore(defaults: nil, appGroupAvailable: false), maintenance: .inert(), tryModel: TryFileModel(),
                             diagnostics: DiagnosticsModel(scanner: scanner ?? ExtensionInventory.noneInstalled, oracle: oracle), notices: notices,
                             updates: updates ?? UpdatesModel(updater: FakeUpdater()))
    }
}

/// The settings in a window of their own: a sidebar of sections on the left, the chosen section
/// on the right. Nothing here knows the window it is in (`SettingsWindowController` makes one).
public final class SettingsWindowView: NSView, SettingsControlHost {
    public let models: SettingsWindowModels
    let state = SurfaceState()
    let nav = WindowState()
    let host: FirstMouseHostingView<SettingsWindowRoot>
    private let dragStrip = TitleDragStrip()
    private var accentWatch: NSObjectProtocol?

    public init(models: SettingsWindowModels) {
        self.models = models
        host = FirstMouseHostingView(rootView: SettingsWindowRoot(models: models, state: state, nav: nav))
        super.init(frame: CGRect(origin: .zero, size: SettingsWindowMetrics.defaultSize))
        host.sizingOptions = []
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
        dragStrip.frame = CGRect(x: 0, y: bounds.height - SettingsWindowMetrics.titleBar, width: bounds.width, height: SettingsWindowMetrics.titleBar)
        dragStrip.autoresizingMask = [.width, .minYMargin]
        dragStrip.isOpen = { [weak self] in self?.state.popUp != nil }
        addSubview(dragStrip)
        state.onPopUp = { [weak self] in self?.watchClicksOutside($0) }
        state.onClose = { [weak self] in self?.onClose?() }
        nav.onSection = { [weak self] section, chosen in
            self?.onSectionShown?(section)
            if chosen { self?.onSectionChange?(section) }
        }
        nav.openFiles = { [weak self] in self?.onOpenFiles?($0) }
        nav.dark = Self.isDark(effectiveAppearance)
        nav.accent = Self.systemAccent(in: effectiveAppearance)
        // The accent is the user's choice in System Settings: it may change while the window is open.
        accentWatch = NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followAccent() }
        }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    // `isolated deinit` (Swift 6) is a plain deinit in Swift 5 mode; the observers are removed by token, which is safe
    // from any thread.
    deinit {
        if let accentWatch { NotificationCenter.default.removeObserver(accentWatch) }
        if let clicksOutside { NSEvent.removeMonitor(clicksOutside) }
    }

    var controlState: SurfaceState { state }

    /// ⌘W (and Esc, when `escapeCloses`).
    public var onClose: (() -> Void)?
    /// The user chose a section (the sidebar, ⌘1–5): the controller remembers it for the next opening. Not told when a
    /// door opens the window on a section (`section`).
    public var onSectionChange: ((SettingsWindowSection) -> Void)?
    /// The pane shows another section, whoever chose it: the window's title follows.
    public var onSectionShown: ((SettingsWindowSection) -> Void)?
    /// ⌘, inside the window: the app's door (it brings the window forward with the ring on the sidebar).
    public var onComma: (() -> Void)?
    /// Files dropped anywhere on the window (`SettingsWindowLink` opens them in Try a File).
    public var onOpenFiles: (([URL]) -> Void)?

    /// Zembil closes its settings window on Escape. Dikiz does not: closing the only window
    /// quits the app, and Quick Look users press Escape out of habit while they look at Try a File. true: Zembil's rule.
    /// The app never sets it; it stays so that Zembil's Escape tests (`SettingsEscapeTests`, a repeat, a key holder, an
    /// open list) run on the ported path unchanged, and the owner's choice is one line to undo.
    public var escapeCloses = false

    /// The section shown. Set by a door (launch, a file, About in the menu): shown, not remembered as the user's choice
    /// (`onSectionChange` is not told).
    public var section: SettingsWindowSection {
        get { nav.section }
        set {
            nav.isProgrammatic = true
            defer { nav.isProgrammatic = false }
            nav.section = newValue
        }
    }

    /// The window is drawn dark (the system's appearance).
    public var isDark: Bool { nav.dark }

    /// What the title strip shows after the section's name (Try a File's file name); nil: nothing.
    public var subtitle: String? { nav.subtitle }

    /// A value is being typed or a list is open: Escape and ⌘ keys belong to that control.
    public var wantsEveryKey: Bool { state.keyHolders > 0 }

    /// For tests and pictures; nil follows the system.
    public var reduceMotionOverride: Bool? { didSet { state.reduceMotion = reduceMotionOverride } }
    public var increaseContrastOverride: Bool? { didSet { state.increaseContrast = increaseContrastOverride } }
    public var reduceTransparencyOverride: Bool? { didSet { state.reduceTransparency = reduceTransparencyOverride } }
    /// The accent as sRGB hex, for tests and pictures; nil follows the user's choice.
    public var accentOverride: UInt32? { didSet { followAccent() } }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        let dark = Self.isDark(effectiveAppearance)
        if nav.dark != dark { nav.dark = dark }
        followAccent()
    }

    private func followAccent() {
        let accent = accentOverride ?? Self.systemAccent(in: effectiveAppearance)
        if nav.accent != accent { nav.accent = accent }
    }

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua])
            .map { $0 == .darkAqua || $0 == .accessibilityHighContrastDarkAqua } ?? true
    }

    /// The user's accent colour as `appearance` resolves it (Graphite included), sRGB.
    static func systemAccent(in appearance: NSAppearance) -> UInt32 {
        var hex = Look.blue
        appearance.performAsCurrentDrawingAppearance {
            guard let c = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return }
            func byte(_ v: CGFloat) -> UInt32 { UInt32((min(1, max(0, v)) * 255).rounded()) }
            hex = byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
        }
        return hex
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        state.isShown = window != nil
        if window == nil { state.popUp = nil }
    }

    public override func layout() {
        super.layout()
        // What the pane has room for: an open list is held inside it.
        let pane = CGSize(width: bounds.width - SettingsWindowMetrics.sidebar, height: bounds.height)
        if state.available != pane { state.available = pane }
    }

    // MARK: keys

    /// ⌘1 … ⌘5 choose a section, ⌘W closes, ⌘M minimises, ⌘, brings the window forward (`onComma`), ⌘F goes to the
    /// shown section's search field. Not while a control holds every key (a value being typed, an open list). The main
    /// menu has ⌘W, ⌘M and ⌘, too; the window acts first. The digits go by the key's place (`NumberRow`): on AZERTY the
    /// row types & é " … without ⇧, and on Turkish Q some of it needs ⌥. The letters go by what the key types
    /// (`Self.isKey`).
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !wantsEveryKey, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard mods == .command else { return super.performKeyEquivalent(with: event) }
        if Self.isKey(event, "w", keyCode: 13) {
            if !event.isARepeat { onClose?() }
            return true
        }
        if Self.isKey(event, "m", keyCode: 46), let window, window.styleMask.contains(.miniaturizable) {
            if !event.isARepeat { window.performMiniaturize(nil) }
            return true
        }
        if Self.isKey(event, ",", keyCode: 43), let onComma {
            if !event.isARepeat { onComma() }
            return true
        }
        if Self.isKey(event, "f", keyCode: 3), let find = state.findField {
            if !event.isARepeat { find() }
            return true
        }
        if let digit = NumberRow.digit(keyCode: event.keyCode), let next = SettingsWindowSection(number: digit) {
            if !event.isARepeat { show(next) }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// The key types `character` with ⌘, as a menu's key equivalent would match it: what it types with ⌘ (a layout's
    /// own ⌘ map gives the Latin letter: ⌘ц on Russian is ⌘W), else what it types alone (Dvorak's ⌘W is where QWERTY has
    /// the comma). A layout that types no Latin letter at all (Russian, Ukrainian, Greek without a ⌘ map) goes by the
    /// key's place on the ANSI keyboard, so ⌘W and ⌘, are never lost there.
    static func isKey(_ event: NSEvent, _ character: Character, keyCode: UInt16) -> Bool {
        let typed = [event.characters, event.charactersIgnoringModifiers].compactMap { $0?.lowercased() }
        if typed.contains(String(character)) { return true }
        let latin = typed.contains { $0.unicodeScalars.contains { $0.isASCII && $0.properties.isAlphabetic || ",.;/".unicodeScalars.contains($0) } }
        return !latin && event.keyCode == keyCode
    }

    public override func cancelOperation(_: Any?) {
        escape(isARepeat: NSApp.currentEvent.map { $0.type == .keyDown && $0.isARepeat } ?? false)
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            escape(isARepeat: event.isARepeat)
        } else {
            super.keyDown(with: event)
        }
    }

    /// Escape reached the window, from a control that had no use for it or from the window itself when nothing is focused
    /// (`SettingsWindow`). Swallowed here, with no beep: the window stays (`escapeCloses` false). Once per press.
    func escape(isARepeat: Bool) {
        guard escapeCloses, !isARepeat, !wantsEveryKey else { return }
        onClose?()
    }

    /// Choose a section as the sidebar does (the pane's content changes at once; Reduce Motion or not, it only fades).
    public func show(_ next: SettingsWindowSection) {
        withAnimation(Look(reduceMotion: state.reduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion).fade) { nav.section = next }
    }

    // MARK: an open list

    private var clicksOutside: Any?

    /// While a list is open, a click in another window of ours (a sheet) closes it without a change (inside the window
    /// `PopUpLayer` catches it).
    private func watchClicksOutside(_ isOpen: Bool) {
        if let clicksOutside { NSEvent.removeMonitor(clicksOutside) }
        clicksOutside = nil
        guard isOpen else { return }
        clicksOutside = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            let window = event.window
            MainActor.assumeIsolated {
                guard let self, window !== self.window else { return }
                self.clickedInAnotherWindow()
            }
            return event
        }
    }

    /// A click in another window of ours: the list closes without a change, as on any click outside it.
    func clickedInAnotherWindow() {
        state.popUp?.dismiss()
    }

    /// The monitor is there only while a list is open (tests).
    var watchesClicksOutside: Bool { clicksOutside != nil }

    // MARK: controls

    func surfaces(in view: NSView) -> [PointerSurfaceView] {
        view.subviews.flatMap { ($0 as? PointerSurfaceView).map { [$0] } ?? surfaces(in: $0) }
    }

    /// The window's own controls in Tab's order (`keyOrder` without the stops of what it hosts).
    func focusOrder() -> [PointerSurfaceView] { keyOrder().compactMap { $0 as? PointerSurfaceView } }

    func blocks(in view: NSView) -> [any SettingsKeyBlock] {
        view.subviews.flatMap { ($0 as? any SettingsKeyBlock).map { [$0] } ?? blocks(in: $0) }
    }

    /// The sidebar first, then the pane in reading order. The pane reads group by group (`ReadingGroup`: what spans the
    /// pane, the left column, the right column, what spans it below them), each top to bottom and a line left to right,
    /// so that two columns are read one after the other, not across. An AppKit block the pane hosts (the preview, a
    /// search field) stands where its frame is, as one place, and gives its own stops there in its own order.
    ///
    /// `extra`, when it is no stop now (it hid or went dim while it had the keyboard), is put where it reads: among its
    /// block's stops by its place, or as a place of its own. Tab and Shift-Tab then go on from there (`moveFocus`).
    func keyOrder(placing extra: NSView?) -> [NSView] {
        let shown = surfaces(in: host).filter { $0.surface.isFocusable && !$0.isHiddenOrHasHiddenAncestor && $0.bounds.width > 0 }
        var placed: [(views: [NSView], frame: CGRect, sidebar: Bool, group: ReadingGroup)] = shown.map {
            ([$0], $0.convert($0.bounds, to: host), $0.surface.voice.role == .tabGroup, $0.readingGroup)
        }
        var extraPlaced = extra.map { extra in shown.contains { $0 === extra } } ?? true
        for block in blocks(in: host) where !block.isHiddenOrHasHiddenAncestor && block.bounds.width > 0 {
            var stops = block.keyViews
            if let extra, !extraPlaced, extra.isDescendant(of: block) {
                extraPlaced = true
                if !stops.contains(where: { $0 === extra }) { stops.insert(extra, at: Self.readingIndex(of: extra, among: stops, in: block)) }
            }
            if !stops.isEmpty { placed.append((stops, block.convert(block.bounds, to: host), false, block.readingGroup)) }
        }
        if let extra, !extraPlaced, extra !== host, extra.isDescendant(of: host) {
            let surface = extra as? PointerSurfaceView
            placed.append(([extra], extra.convert(extra.bounds, to: host), surface?.surface.voice.role == .tabGroup, surface?.readingGroup ?? .pane))
        }
        return placed.sorted { a, b in
            if a.sidebar != b.sidebar { return a.sidebar }
            if a.group != b.group { return a.group < b.group }
            return abs(a.frame.midY - b.frame.midY) > 8 ? a.frame.midY < b.frame.midY : a.frame.minX < b.frame.minX
        }.flatMap(\.views)
    }

    /// Where `view` reads among a block's stops: before the first stop below its line, or on its line to its right.
    private static func readingIndex(of view: NSView, among stops: [NSView], in block: NSView) -> Int {
        let at = view.convert(view.bounds, to: block)
        return stops.firstIndex { stop in
            let frame = stop.convert(stop.bounds, to: block)
            return abs(frame.midY - at.midY) > 8 ? frame.midY > at.midY : frame.minX > at.minX
        } ?? stops.count
    }

    /// The list of the open pop-up control, as VoiceOver sees it (role list); nil while none is open. A list that is
    /// fading out after closing is not open, even while another opens beside it.
    func openList() -> PointerSurfaceView? {
        guard let open = state.popUp else { return nil }
        return surfaces(in: host).first { $0.surface.voice.role == .list && $0.surface.owner === open }
    }

    func openListForTesting() -> PointerSurfaceView? { openList() }

    /// The sidebar, when the window opens from the keyboard (⌘,).
    public func focusSidebar() {
        layoutSubtreeIfNeeded()
        if let first = focusOrder().first { return first.takeFocus(byKeyboard: true) }
        // The first opening: the page is drawn on the run loop's next turn, and its controls with it.
        RunLoop.main.perform { [weak self] in MainActor.assumeIsolated { self?.focusOrder().first?.takeFocus(byKeyboard: true) } }
    }

    /// What VoiceOver can reach, one line per control, frames from the window's top left.
    public func describeForTesting() -> String {
        focusOrder().map { view in
            let frame = view.convert(view.bounds, to: host)
            let choices = (view.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement)?.accessibilityLabel() }
            return "\(view.accessibilityRole()?.rawValue ?? "-") \"\(view.accessibilityLabel() ?? "")\" = \(view.accessibilityValue() ?? "-")"
                + " @\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
                + (choices.isEmpty ? "" : " [\(choices.joined(separator: ", "))]")
        }.joined(separator: "\n")
    }

    /// Frames of the controls, by VoiceOver name, from the window's top left; for the tests' budgets.
    func framesForTesting() -> [String: CGRect] {
        Dictionary(focusOrder().map { ($0.accessibilityLabel() ?? "", $0.convert($0.bounds, to: host)) }, uniquingKeysWith: { a, _ in a })
    }

    /// The words the pane shows that are not a control and tell where they stand (`tellsWhere`: a note, a sentence),
    /// with their frames from the window's top left; for the tests' budgets.
    func textFramesForTesting() -> [String: CGRect] { state.textFrames }

    /// The labels that must stand whole (`fitsWhole`), with where they stand and how they are set; for the tests' check
    /// that none is cut.
    func titleFitsForTesting() -> [String: TitleFit] { state.titleFits }

    /// What an open list shows; "closed" when none is.
    public var popUpSummary: String { state.popUp?.summary ?? "closed" }

    /// The shown section's pop-up button pressed as VoiceOver does (no keyboard, no click); false when it has none.
    public func pressPopUpForTesting() -> Bool {
        guard let button = surfaces(in: host).first(where: { $0.surface.voice.role == .popUpButton && !$0.isHiddenOrHasHiddenAncestor }) else { return false }
        return button.accessibilityPerformPress()
    }

    /// Hover at a point in the window's coordinates: tracking areas do not see injected moves.
    public func hoverForTesting(atWindowPoint point: CGPoint?) {
        let all = surfaces(in: host)
        let hit = point.flatMap { point in all.last { $0.bounds.contains($0.convert(point, from: nil)) } }
        for surface in all where surface !== hit { surface.surface.onHover?(nil) }
        if let hit, let point { hit.surface.onHover?(hit.convert(point, from: nil)) }
    }

    /// The title strip, which moves and zooms the window (tests).
    var titleStrip: TitleDragStrip { dragStrip }
}

/// What a double click on a window's title bar does, as the user chose it in System Settings → Desktop & Dock
/// ("Double-click a window's title bar to"): `AppleActionOnDoubleClick` in the global domain. Zoom, minimise or nothing;
/// "Fill" (window tiling) has no public call, and zoom is the nearest. Older systems kept only
/// `AppleMiniaturizeOnDoubleClick`.
public enum TitleBarDoubleClick: Equatable, Sendable {
    case zoom, minimize, none

    public static func from(action: String?, legacyMinimize: Bool) -> Self {
        switch action {
        case "Minimize": .minimize
        case "None": .none
        case "Maximize", "Fill", "Zoom": .zoom
        default: legacyMinimize ? .minimize : .zoom
        }
    }

    /// The user's choice now (read at each double click: System Settings may change it while the window is open).
    public static func current(_ defaults: UserDefaults = .standard) -> Self {
        from(action: defaults.string(forKey: "AppleActionOnDoubleClick"), legacyMinimize: defaults.bool(forKey: "AppleMiniaturizeOnDoubleClick"))
    }
}

/// The strip under the title bar: dragging it moves the window, a double click does what the user chose for title bars
/// (zoom, minimise or nothing; `TitleBarDoubleClick`). Everything else in the window is a control or the page; the
/// hosting view under it does not move the window.
final class TitleDragStrip: NSView {
    /// A list hangs over the strip: its rows take the clicks.
    var isOpen: () -> Bool = { false }
    /// The user's choice for a double click on a title bar; tests give their own.
    var doubleClick: () -> TitleBarDoubleClick = { TitleBarDoubleClick.current() }
    /// What a double click does to the window; tests record it instead.
    lazy var perform: (TitleBarDoubleClick) -> Void = { [weak self] action in
        switch action {
        case .zoom: self?.window?.performZoom(nil)
        case .minimize: self?.window?.performMiniaturize(nil)
        case .none: break
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { isOpen() ? nil : super.hitTest(point) }
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            perform(doubleClick())
        } else {
            window?.performDrag(with: event)
        }
    }

    override func isAccessibilityElement() -> Bool { false }
}
