// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Controls/PointerSurface.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: comments for Dikiz (no account cards, no panel); a control's help is its tooltip too.
import AppKit
import SwiftUI

/// What holds the controls: the settings window (`SettingsWindowView`, feat/v2-settings-window; the panel's surface held them before).
/// Tab goes round its `keyOrder` (its own controls, `focusOrder`, and the stops of AppKit views it hosts, such as the
/// account cards), an open list is its `openList`, and its state says whether a list is open.
@MainActor
protocol SettingsControlHost: NSView {
    var controlState: SurfaceState { get }
    func focusOrder() -> [PointerSurfaceView]
    /// Tab's stops in reading order, with `extra` set where it reads even when it is no stop now (hidden, or dimmed).
    func keyOrder(placing extra: NSView?) -> [NSView]
    func openList() -> PointerSurfaceView?
}

extension SettingsControlHost {
    /// Tab's stops in reading order.
    func keyOrder() -> [NSView] { keyOrder(placing: nil) }

    /// Tab (or Shift-Tab) from `current`: the next (or previous) stop in reading order, round at the ends. A control that
    /// hid or went dim while it had the keyboard (an account card's "Switch" once its account is the active one, "Sign in
    /// another account" while a sign-in runs, "Keep" once pressed) is no stop any more but keeps its place, so Tab goes on
    /// from where it was rather than doing nothing (review of feat/acct-settings).
    func moveFocus(from current: NSView, backwards: Bool) {
        if let stop = stop(after: current, backwards: backwards) { SettingsKeyboard.focus(stop) }
    }

    /// The stop that reads after (or before) `current`, round at the ends; nil when there is no other.
    func stop(after current: NSView, backwards: Bool) -> NSView? {
        let order = keyOrder(placing: current)
        guard let here = order.firstIndex(where: { $0 === current }), order.count > 1 else { return nil }
        return order[(here + (backwards ? order.count - 1 : 1)) % order.count]
    }
}

@MainActor
enum SettingsKeyboard {
    /// The keyboard to a stop, as Tab brings it: one of the window's controls shows its halo; a hosted AppKit control
    /// (an account card's switch or button) shows the system's ring, which it draws when the keyboard, not a click, put it
    /// there, and is scrolled into sight.
    static func focus(_ view: NSView) {
        if let surface = view as? PointerSurfaceView { return surface.takeFocus(byKeyboard: true) }
        view.window?.makeFirstResponder(view)
        view.scrollToVisible(view.bounds.insetBy(dx: -8, dy: -24))
    }
}

/// What VoiceOver hears about a control.
struct ControlVoice: Equatable {
    var role: NSAccessibility.Role = .button
    var label: String
    var value: String?
    /// For choices: this one is chosen.
    var isSelected: Bool?
    var help: String?
    /// For a pop-up button: its list is open.
    var isExpanded: Bool?
    /// false: VoiceOver says the control is dimmed.
    var isEnabled = true
}

/// One choice inside a control that holds several (a card, a segment). VoiceOver sees each of them.
struct VoiceChoice: Equatable {
    var label: String
    var isSelected: Bool
    /// In the control's coordinates.
    var frame: CGRect
    /// Read after a pause, as a control's help is: a language's name in the language the app is shown in.
    var help: String? = nil
    /// In an open list: the row the keyboard is on. It is the list's selected child, and VoiceOver's focus is there.
    var isHighlighted = false
}

/// The input side of every control in the surface: one transparent AppKit view on top of what SwiftUI draws. It takes the
/// first click of a panel that is not key, gets the wheel, modifiers and double clicks that SwiftUI gestures do not, has
/// a keyboard focus of its own, and speaks to VoiceOver. Coordinates are those of the SwiftUI view (top-left origin).
struct PointerSurface: NSViewRepresentable {
    struct Press {
        var point: CGPoint
        var clicks: Int
        var modifiers: NSEvent.ModifierFlags
        /// On the control, or so close that the finger meant it.
        var isInside: Bool
    }

    var voice: ControlVoice
    var choices: [VoiceChoice] = []
    var isFocusable = true
    /// false for a layer that only catches the pointer (the click outside an open list); VoiceOver skips it.
    var isAccessible = true
    var onDown: ((Press) -> Void)?
    /// A right or middle click (`onDown` hears only the left button).
    var onOtherDown: ((Press) -> Void)?
    var onDrag: ((Press) -> Void)?
    var onUp: ((Press) -> Void)?
    /// nil when the pointer has left.
    var onHover: ((CGPoint?) -> Void)?
    /// Horizontal and vertical movement in points. Return false to let the page scroll.
    var onScroll: ((NSEvent) -> Bool)?
    /// Return false for keys the control has no use for.
    var onKey: ((NSEvent) -> Bool)?
    /// true when the focus came from the keyboard and should be visible.
    var onFocus: ((Bool) -> Void)?
    /// The keyboard moved on to something else.
    var onBlur: (() -> Void)?
    /// Space, Return and VoiceOver's press.
    var onActivate: (() -> Void)?
    /// VoiceOver's up and down, and nothing else.
    var onAdjust: ((Int) -> Void)?
    /// VoiceOver pressed one of the `choices`.
    var onChoose: ((Int) -> Void)?
    var cursor: ((CGPoint) -> NSCursor?)?
    /// What the view stands for, when that is more than its place in the layout: the open list's session. A list that
    /// fades out and the one that opens after it are told apart by it.
    var owner: AnyObject?

    func makeNSView(context: Context) -> PointerSurfaceView {
        let view = PointerSurfaceView(surface: self)
        view.readingGroup = context.environment.readingGroup
        return view
    }

    func updateNSView(_ view: PointerSurfaceView, context: Context) {
        view.surface = self
        view.readingGroup = context.environment.readingGroup
    }
}

final class PointerSurfaceView: NSView {
    var surface: PointerSurface { didSet { voiceChanged(from: oldValue) } }
    private var tracking: NSTrackingArea?
    private var hovered = false
    private(set) var isPressed = false
    /// Its group in the settings window's reading order (the surface reads top to bottom and does not ask).
    var readingGroup = ReadingGroup.pane

    init(surface: PointerSurface) {
        self.surface = surface
        super.init(frame: .zero)
        focusRingType = .none // drawn by the control itself
        toolTip = surface.voice.help
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private func press(_ event: NSEvent) -> PointerSurface.Press {
        let point = convert(event.locationInWindow, from: nil)
        let isClick = [.leftMouseDown, .leftMouseUp, .leftMouseDragged].contains(event.type)
        return PointerSurface.Press(point: point, clicks: isClick ? event.clickCount : 0, modifiers: event.modifierFlags,
                                    isInside: bounds.insetBy(dx: -4, dy: -4).contains(point))
    }

    // MARK: pointer

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        if surface.isFocusable, window?.firstResponder !== self { takeFocus(byKeyboard: false) }
        surface.onDown?(press(event))
    }

    override func rightMouseDown(with event: NSEvent) {
        if let other = surface.onOtherDown { other(press(event)) } else { super.rightMouseDown(with: event) }
    }

    override func otherMouseDown(with event: NSEvent) {
        if let other = surface.onOtherDown { other(press(event)) } else { super.otherMouseDown(with: event) }
    }

    override func mouseDragged(with event: NSEvent) { surface.onDrag?(press(event)) }

    override func mouseUp(with event: NSEvent) {
        isPressed = false
        surface.onUp?(press(event))
        if hovered, !bounds.contains(press(event).point) { hover(nil) }
    }

    override func scrollWheel(with event: NSEvent) {
        if surface.onScroll?(event) != true { super.scrollWheel(with: event) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { pointer(at: press(event).point) }
    override func mouseMoved(with event: NSEvent) { pointer(at: press(event).point) }
    override func mouseExited(with _: NSEvent) { if !isPressed { hover(nil) } }

    /// Tracking areas do not know what lies above them: while a list is open over the surface, the controls under it
    /// stay dark (a foot button would light up beside the list's edge). The list and its catcher still hear the pointer.
    private func pointer(at point: CGPoint) {
        guard hearsPointer else {
            if hovered { hover(nil) }
            return
        }
        hover(point)
    }

    var hearsPointer: Bool { surface.voice.role == .list || !surface.isAccessible || enclosingSettings?.controlState.popUp == nil }

    /// Also called by the demo: injected events do not reach tracking areas.
    func hover(_ point: CGPoint?) {
        hovered = point != nil
        surface.onHover?(point)
        if let point, let cursor = surface.cursor?(point) {
            cursor.set()
        } else if surface.cursor != nil {
            NSCursor.arrow.set()
        }
    }

    // MARK: keyboard

    private var focusFromKeyboard = false
    override var acceptsFirstResponder: Bool { surface.isFocusable }

    func takeFocus(byKeyboard: Bool) {
        focusFromKeyboard = byKeyboard
        window?.makeFirstResponder(self)
        focusFromKeyboard = false
        if byKeyboard { scrollToVisible(bounds.insetBy(dx: 0, dy: -24)) }
    }

    override func becomeFirstResponder() -> Bool {
        surface.onFocus?(focusFromKeyboard)
        return true
    }

    override func resignFirstResponder() -> Bool {
        surface.onFocus?(false)
        surface.onBlur?()
        return true
    }

    override func keyDown(with event: NSEvent) {
        if surface.onKey?(event) == true { return }
        switch event.keyCode {
        case 48 where event.modifierFlags.isDisjoint(with: [.command, .control, .option]):
            moveFocus(backwards: event.modifierFlags.contains(.shift))
        case 49 where surface.onActivate != nil, 36 where surface.onActivate != nil:
            if !event.isARepeat { surface.onActivate?() }
        default: super.keyDown(with: event)
        }
    }

    /// Tab goes round inside the settings window, in reading order, through what it hosts too (the account cards).
    private func moveFocus(backwards: Bool) {
        enclosingSettings?.moveFocus(from: self, backwards: backwards)
    }

    /// The surface or the settings window the control lies in (`SettingsControlHost`).
    private var enclosingSettings: (any SettingsControlHost)? {
        var view: NSView? = superview
        while let next = view, !(next is any SettingsControlHost) { view = next.superview }
        return view as? any SettingsControlHost
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { surface.isAccessible }
    override func accessibilityRole() -> NSAccessibility.Role? { surface.voice.role }
    override func accessibilityLabel() -> String? { surface.voice.label }
    override func accessibilityHelp() -> String? { surface.voice.help }
    override func isAccessibilitySelected() -> Bool { surface.voice.isSelected ?? false }
    override func isAccessibilityExpanded() -> Bool { surface.voice.isExpanded ?? false }
    override func isAccessibilityEnabled() -> Bool { surface.voice.isEnabled }

    override func accessibilityValue() -> Any? {
        if let value = surface.voice.value { return value }
        return surface.voice.isSelected.map { $0 ? 1 : 0 }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let activate = surface.onActivate else { return false }
        activate()
        return true
    }

    override func accessibilityChildren() -> [Any]? {
        guard !surface.choices.isEmpty else { return nil }
        return choiceElements()
    }

    /// The same element for a choice as long as the choices are as many: VoiceOver's focus can rest on one, and a
    /// notification about it names what VoiceOver already knows.
    private var elements: [ChoiceElement] = []

    private func choiceElements() -> [ChoiceElement] {
        let choices = surface.choices
        if elements.count != choices.count {
            elements = choices.indices.map { index in ChoiceElement { [weak self] in self?.surface.onChoose?(index) } }
        }
        for (element, choice) in zip(elements, choices) {
            element.setAccessibilityRole(.radioButton)
            element.setAccessibilityLabel(choice.label)
            element.setAccessibilityValue(choice.isSelected ? 1 : 0)
            element.setAccessibilityHelp(choice.help)
            element.setAccessibilitySelected(choice.isHighlighted)
            element.setAccessibilityFocused(choice.isHighlighted)
            element.setAccessibilityParent(self)
            // Parent space is not flipped.
            element.setAccessibilityFrameInParentSpace(CGRect(x: choice.frame.minX, y: bounds.height - choice.frame.maxY, width: choice.frame.width, height: choice.frame.height))
        }
        return elements
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        // The frames in parent space hang from the top.
        if !elements.isEmpty { _ = choiceElements() }
    }

    /// The row the keyboard is on in an open list.
    var highlightedElement: ChoiceElement? {
        guard let index = surface.choices.firstIndex(where: \.isHighlighted) else { return nil }
        return choiceElements()[index]
    }

    override func accessibilitySelectedChildren() -> [Any]? {
        guard let highlighted = highlightedElement else { return super.accessibilitySelectedChildren() }
        return [highlighted]
    }

    /// An open pop-up keeps the keyboard, but what it is on is a row of its list: that is where VoiceOver's focus is,
    /// as in a menu. Closed, the button itself.
    override var accessibilityFocusedUIElement: Any? {
        // Asked by AppKit on the main thread, though the property is not marked so.
        nonisolated(unsafe) var row: ChoiceElement?
        MainActor.assumeIsolated { row = surface.voice.isExpanded == true ? enclosingSettings?.openList()?.highlightedElement : nil }
        return row ?? super.accessibilityFocusedUIElement
    }

    /// VoiceOver follows the list: into it when it opens, from row to row as the keys (or the pointer) move the
    /// highlight, and back to the button when it closes.
    private func voiceChanged(from old: PointerSurface) {
        // What VoiceOver reads after a pause is what the pointer shows after one: the longer words a short line leaves out.
        if toolTip != surface.voice.help { toolTip = surface.voice.help }
        guard window != nil else { return }
        let was = old.choices.firstIndex(where: \.isHighlighted), now = surface.choices.firstIndex(where: \.isHighlighted)
        if was != now, now != nil, isTheOpenList, let row = highlightedElement {
            VoicePost.post(self, .selectedChildrenChanged)
            VoicePost.post(row, .focusedUIElementChanged)
        }
        if old.voice.isExpanded == true, surface.voice.isExpanded != true, window?.firstResponder === self {
            VoicePost.post(self, .focusedUIElementChanged)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, isTheOpenList, let row = highlightedElement else { return }
        VoicePost.post(self, .created)
        VoicePost.post(row, .focusedUIElementChanged)
    }

    /// The list of the pop-up that is open now, not one that fades out.
    private var isTheOpenList: Bool { surface.voice.role == .list && enclosingSettings?.openList() === self }

    override func accessibilityPerformIncrement() -> Bool { adjust(1) }
    override func accessibilityPerformDecrement() -> Bool { adjust(-1) }

    private func adjust(_ direction: Int) -> Bool {
        guard let adjust = surface.onAdjust else { return false }
        adjust(direction)
        return true
    }

    // Offer only what the control can do.
    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(accessibilityPerformPress): surface.onActivate != nil
        case #selector(accessibilityPerformIncrement), #selector(accessibilityPerformDecrement): surface.onAdjust != nil
        default: super.isAccessibilitySelectorAllowed(selector)
        }
    }
}

/// Every notification the controls post to VoiceOver goes through here; tests listen to what it would hear.
@MainActor
enum VoicePost {
    static var listener: ((Any, NSAccessibility.Notification) -> Void)?

    static func post(_ element: Any, _ notification: NSAccessibility.Notification) {
        listener?(element, notification)
        NSAccessibility.post(element: element, notification: notification)
    }
}

final class ChoiceElement: NSAccessibilityElement {
    private let press: @MainActor () -> Void

    init(press: @escaping @MainActor () -> Void) {
        self.press = press
        super.init()
    }

    override func accessibilityPerformPress() -> Bool {
        let press = press
        MainActor.assumeIsolated { press() }
        return true
    }
}

extension NSEvent {
    enum Arrow { case left, right, up, down }

    var arrow: Arrow? {
        switch keyCode {
        case 123: .left
        case 124: .right
        case 125: .down
        case 126: .up
        default: nil
        }
    }
}

/// Our own focus ring: a soft accent halo, only for keyboard focus.
struct FocusHalo<S: InsettableShape>: View {
    @Environment(\.look) private var look
    var shape: S
    var isOn: Bool

    var body: some View {
        shape.inset(by: -3).strokeBorder(look.accent.opacity(isOn ? 0.9 : 0), lineWidth: 2)
            .shadow(color: look.accent.opacity(isOn ? 0.5 : 0), radius: 4)
            .animation(look.fade, value: isOn)
            .allowsHitTesting(false)
    }
}
