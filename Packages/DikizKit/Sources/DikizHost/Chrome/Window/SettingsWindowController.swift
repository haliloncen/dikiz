// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Window/SettingsWindowController.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: a regular app's window (normal level, no hand-back, no level or activation following, no full
// screen, no maximum size, not restorable); the title is "Dikiz — <section>"; Esc never closes (SettingsWindowView); the
// first frame is centred on the screen (no panel to keep clear of).
import AppKit
import Core

/// Where the settings window keeps its size, place and section between openings. The app passes its own defaults
/// (`works.halil.dikiz`, never the App Group); tests, pictures and live checks keep them in memory, so they never
/// touch the user's.
@MainActor
public protocol SettingsWindowMemory: AnyObject {
    var frame: String? { get set }
    var section: String? { get set }
}

@MainActor
public final class MemorySettingsWindowMemory: SettingsWindowMemory {
    public var frame: String?
    public var section: String?
    public init() {}
}

@MainActor
public final class DefaultsSettingsWindowMemory: SettingsWindowMemory {
    public static let frameKey = "settingsWindow.frame"
    public static let sectionKey = "settingsWindow.section"
    private let defaults: UserDefaults
    public init(_ defaults: UserDefaults) { self.defaults = defaults }
    public var frame: String? {
        get { defaults.string(forKey: Self.frameKey) }
        set { defaults.set(newValue, forKey: Self.frameKey) }
    }

    public var section: String? {
        get { defaults.string(forKey: Self.sectionKey) }
        set { defaults.set(newValue, forKey: Self.sectionKey) }
    }
}

/// Makes the app active when the window is opened by the user's act. The app passes `SystemActivator`; tests pass a fake
/// that only records, and pictures and live checks pass none: nothing here may take the focus from the user's app by
/// itself.
@MainActor
public protocol SettingsWindowActivator: AnyObject {
    /// Dikiz is the active app (it has the keyboard and the menu bar).
    var isActive: Bool { get }
    /// The window was opened by the user's act: Dikiz becomes active, so that the window gets the keyboard.
    func activate()
}

/// The real one: `NSApp.activate()`. Only the app's own run uses it, never a test or a picture.
@MainActor
public final class SystemActivator: SettingsWindowActivator {
    public init() {}
    public var isActive: Bool { NSApp.isActive }
    public func activate() { NSApp.activate() }
}

/// A screen as the window's placement sees it: its whole frame and the part the menu bar and the Dock leave.
public struct SettingsScreenArea: Equatable, Sendable {
    public var frame: CGRect
    public var visible: CGRect

    public init(frame: CGRect, visible: CGRect) {
        self.frame = frame
        self.visible = visible
    }

    @MainActor init(_ screen: NSScreen) { self.init(frame: screen.frame, visible: screen.visibleFrame) }
}

/// A titled window without a visible title: the system's buttons over the sidebar, the section's name over the pane, the
/// whole content on the window's own blur. Key and main, as a normal window is.
final class SettingsWindow: NSWindow {
    /// The content, which knows whether a control holds the keys and what Escape does.
    weak var settings: SettingsWindowView?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // Escape with no control focused: a click opens the window without a ring, so the window is its own first responder
    // and the key never passes the view; without these it would go on to the app and beep. The view swallows it
    // (Dikiz: Esc never closes the window).
    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 53, let settings else { return super.keyDown(with: event) }
        settings.escape(isARepeat: event.isARepeat)
    }

    override func cancelOperation(_ sender: Any?) {
        guard let settings else { return super.cancelOperation(sender) }
        settings.escape(isARepeat: NSApp.currentEvent.map { $0.type == .keyDown && $0.isARepeat } ?? false)
    }
}

/// Makes, shows and remembers the settings window. Nothing here activates the app by
/// itself: the `activator` is the app's (the user's launch, click or ⌘, comes first); a test, a picture or a live check
/// passes no real activator.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    public let view: SettingsWindowView
    public let window: NSWindow
    private let memory: SettingsWindowMemory
    /// Makes the app active when the window opens; nil: never (tests, pictures, live checks).
    public var activator: (any SettingsWindowActivator)?
    /// The window went away (✕, ⌘W): the app then quits (`applicationShouldTerminateAfterLastWindowClosed`).
    public var onClose: (() -> Void)?
    /// The displays and the pointer; tests give made-up ones.
    var screens: @MainActor () -> [SettingsScreenArea] = { NSScreen.screens.map { SettingsScreenArea($0) } }
    var pointer: @MainActor () -> CGPoint = { NSEvent.mouseLocation }
    /// Puts the window in front: key and in front, or in front regardless (the activation was declined). Tests record it
    /// instead, so that no window comes on screen.
    var orderFront: @MainActor (_ window: NSWindow, _ regardless: Bool) -> Void = { window, regardless in
        if regardless { window.orderFrontRegardless() } else { window.makeKeyAndOrderFront(nil) }
    }
    /// Runs the check for a declined activation a moment after the request (`activationWait`): `NSApp.activate()` only
    /// asks, and the app turns active some run-loop turns later. Tests run it when they choose.
    var afterActivation: @MainActor (_ check: @escaping @MainActor () -> Void) -> Void = { check in
        Task { @MainActor in
            try? await Task.sleep(for: SettingsWindowController.activationWait)
            check()
        }
    }
    /// How long a granted activation may take before the window comes forward regardless.
    static let activationWait: Duration = .milliseconds(250)
    /// An opening asked to activate the app and it has not come through yet; cleared when the window closes meanwhile.
    private var awaitsActivation = false

    public init(view: SettingsWindowView, memory: SettingsWindowMemory? = nil) {
        self.view = view
        self.memory = memory ?? MemorySettingsWindowMemory()
        let window = SettingsWindow(contentRect: CGRect(origin: .zero, size: SettingsWindowMetrics.defaultSize),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.settings = view
        self.window = window
        super.init()
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // An empty toolbar in the unified style: the title bar is as tall as the strip the content leaves for it, and the
        // window's buttons sit in its middle, inside the sidebar's card (as System Settings has them).
        let toolbar = NSToolbar(identifier: "works.halil.dikiz.window")
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.contentMinSize = SettingsWindowMetrics.minimumSize
        // A regular app's window stays on its Space; the green button zooms (no full screen).
        window.collectionBehavior = [.fullScreenNone]
        window.tabbingMode = .disallowed
        window.animationBehavior = .documentWindow
        window.contentView = Self.backdrop(around: view)
        window.delegate = self
        view.onClose = { [weak self] in self?.close() }
        // Only the user's choice is remembered; a door that opens the window on its section is not.
        view.onSectionChange = { [weak self] in self?.memory.section = $0.rawValue }
        view.onSectionShown = { [weak self] _ in self?.updateTitle() }
        if let remembered { view.section = remembered }
        updateTitle()
    }

    /// The window's own blur under the content: what lies behind the window. Off screen it draws nothing; the wash over it
    /// is what pictures show.
    private static func backdrop(around view: SettingsWindowView) -> NSView {
        let glass = NSVisualEffectView(frame: view.frame)
        glass.material = .underWindowBackground
        glass.blendingMode = .behindWindow
        glass.state = .active
        view.frame = glass.bounds
        view.autoresizingMask = [.width, .height]
        glass.addSubview(view)
        return glass
    }

    /// On screen, or in the Dock as a miniature (minimised with ⌘M or the yellow button): still open, so that the next
    /// opening brings it back where it was instead of placing it anew.
    public var isOpen: Bool { Self.isOpen(visible: window.isVisible, miniaturized: window.isMiniaturized) }

    static func isOpen(visible: Bool, miniaturized: Bool) -> Bool { visible || miniaturized }

    /// The section the user chose last (the sidebar, ⌘1–5), kept between openings; nil before the first choice.
    public var remembered: SettingsWindowSection? { memory.section.flatMap(SettingsWindowSection.init(rawValue:)) }

    /// The window's title (hidden, but VoiceOver, Mission Control and the Window menu say it): "Dikiz — General".
    public static func title(for section: SettingsWindowSection) -> String {
        Brand.displayName + " — " + section.title
    }

    private func updateTitle() { window.title = Self.title(for: view.section) }

    /// Opens on `section`, on the screen the user is working on, and brings it forward. nil: the section the user chose
    /// last when the window was closed, the one it shows when it is open. A section given here is shown, not
    /// remembered: only the user's own choice is (`remembered`). `byKeyboard`: the sidebar takes the keyboard with its
    /// ring (⌘,).
    public func show(_ section: SettingsWindowSection? = nil, byKeyboard: Bool = false) {
        let wasOpen = isOpen
        if let section {
            view.section = section
        } else if !wasOpen, let remembered {
            view.section = remembered
        }
        if !wasOpen { place() }
        // A miniature in the Dock comes back where it was.
        if window.isMiniaturized { window.deminiaturize(nil) }
        activator?.activate()
        orderFront(window, false)
        // Activation is only a request from macOS 14 on, and a granted one arrives some turns later (`isActive` is still
        // false right after the call). When the system declines it, `makeKeyAndOrderFront` leaves the window behind the
        // app in front: still not active a moment later, the window comes forward all the same.
        if let activator, !activator.isActive {
            awaitsActivation = true
            afterActivation { [weak self] in
                guard let self, self.awaitsActivation else { return }
                self.awaitsActivation = false
                if !activator.isActive { self.orderFront(self.window, true) }
            }
        }
        if byKeyboard { view.focusSidebar() }
    }

    public func close() { window.performClose(nil) }

    // MARK: place

    /// Where the window opens (`frame(stored:on:screens:)`), on the screen the user is working on.
    func place() {
        let screens = screens()
        guard let target = Self.workingScreen(screens, pointer: pointer()) else { return }
        window.setFrame(Self.frame(stored: memory.frame.map(NSRectFromString), on: target, screens: screens), display: false)
    }

    /// The one under the pointer, else the one with the menu bar.
    static func workingScreen(_ screens: [SettingsScreenArea], pointer: CGPoint) -> SettingsScreenArea? {
        screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? screens.first
    }

    /// The size it was left at, where it was left when that is this screen; left on another screen, at the same place
    /// relative to this one (as much of the free room on each side as before); its screen gone, centred. Always inside
    /// the visible part: never larger than it (down to the window's minimum), its title strip, the only place to drag it
    /// by, never out of it. Nothing stored: `firstFrame`.
    static func frame(stored: CGRect?, on target: SettingsScreenArea, screens: [SettingsScreenArea]) -> CGRect {
        guard let stored, stored.width > 0, stored.height > 0 else { return firstFrame(in: target.visible) }
        let area = target.visible, least = SettingsWindowMetrics.minimumSize
        let size = CGSize(width: max(least.width, min(stored.width, area.width)), height: max(least.height, min(stored.height, area.height)))
        let home = screens.max { overlap($0.frame, stored) < overlap($1.frame, stored) }.flatMap { overlap($0.frame, stored) > 0 ? $0 : nil }
        var origin: CGPoint
        if let home, home == target {
            // Its top edge stays where it was: that is where the title strip is.
            origin = CGPoint(x: stored.minX, y: stored.maxY - size.height)
        } else if let home {
            let from = home.visible
            func share(_ offset: CGFloat, of room: CGFloat) -> CGFloat { room > 0 ? min(1, max(0, offset / room)) : 0.5 }
            let x = share(stored.minX - from.minX, of: from.width - stored.width), y = share(stored.minY - from.minY, of: from.height - stored.height)
            origin = CGPoint(x: area.minX + x * (area.width - size.width), y: area.minY + y * (area.height - size.height))
        } else {
            origin = CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        }
        return constrained(CGRect(origin: CGPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: size), to: area)
    }

    /// Whole inside `area` when it fits; on a screen smaller than the window's minimum, its top left corner (the buttons
    /// and the title strip) inside.
    static func constrained(_ frame: CGRect, to area: CGRect) -> CGRect {
        var origin = frame.origin
        origin.x = frame.width > area.width ? area.minX : min(max(origin.x, area.minX), area.maxX - frame.width)
        origin.y = frame.height > area.height ? area.maxY - frame.height : min(max(origin.y, area.minY), area.maxY - frame.height)
        return CGRect(origin: origin, size: frame.size)
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let common = a.intersection(b)
        return common.isNull ? 0 : common.width * common.height
    }

    /// Centred in the visible part of the screen, at the first size (smaller on a smaller screen). Zembil also kept clear
    /// of its drop-down panel; Dikiz has none.
    static func firstFrame(in area: CGRect) -> CGRect {
        let size = CGSize(width: min(SettingsWindowMetrics.defaultSize.width, area.width), height: min(SettingsWindowMetrics.defaultSize.height, area.height))
        let origin = CGPoint(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded())
        return CGRect(origin: origin, size: size)
    }

    // MARK: NSWindowDelegate

    /// A value being typed or a list that is open ends when the window loses the keyboard (another app, a sheet's
    /// parent going away): the control that holds every key lets go of it.
    public func windowDidResignKey(_: Notification) {
        if view.wantsEveryKey, window.attachedSheet == nil { window.makeFirstResponder(nil) }
    }

    public func windowDidMove(_: Notification) { remember() }
    public func windowDidEndLiveResize(_: Notification) { remember() }

    public func windowWillClose(_: Notification) {
        awaitsActivation = false
        remember()
        onClose?()
    }

    private func remember() { memory.frame = NSStringFromRect(window.frame) }
}
