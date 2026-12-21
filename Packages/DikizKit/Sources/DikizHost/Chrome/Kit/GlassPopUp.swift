// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Controls/GlassPopUp.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: comments for Dikiz. No pane uses it yet: it is kept, with its tests, for the window's language
// choice (20 languages are next, too many for segments), and the window's Esc, click-outside and key-holder paths are
// built around `SurfaceState.popUp`.
import AppKit
import Observation
import SwiftUI

/// One choice of a `GlassPopUp`.
struct PopUpItem: Equatable {
    var title: String
    /// Quieter, after the title on the button and in the list: "System · Türkçe".
    var inline: String?
    /// Quieter, on the right of the row in the list only: a language's name in the language the app is shown in.
    var trailing: String?
    /// What VoiceOver reads.
    var voice: String
    /// Language of the title, so that its script is drawn with that language's forms (Japanese and Chinese Han).
    var locale: String?
    /// Names typing finds it by, from their first letters.
    var keys: [String] = []
    /// A hairline follows it in the list ("System", then the languages).
    var endsGroup = false
    /// A small caption above it in the list, opening a group ("Your sounds").
    var groupTitle: String? = nil
}

/// Sizes of the pop-up button and its list.
enum PopUpMetrics {
    static let button: CGFloat = 34
    static let buttonRadius: CGFloat = 10
    static let row: CGFloat = 28
    static let rowRadius: CGFloat = 7
    /// Between the list's edge and its rows.
    static let inset: CGFloat = 5
    static let separator: CGFloat = 9
    /// A group's caption above its first row.
    static let groupCaption: CGFloat = 20
    static let radius: CGFloat = 12
    /// Between the button and the list.
    static let gap: CGFloat = 6
    /// The list keeps this far from the surface's edges.
    static let margin: CGFloat = 8
    /// Rows in sight at most; the half row says that the list goes on.
    static let mostRows: CGFloat = 11.5
    /// Room for the check mark, before the title.
    static let check: CGFloat = 24
    static let trailingPadding: CGFloat = 10
    /// Between the title and the name on the right.
    static let between: CGFloat = 12

    static var chosenFont: NSFont { .systemFont(ofSize: 13, weight: .semibold) }
    static var detailFont: NSFont { .systemFont(ofSize: 12, weight: .regular) }

    /// Top of each row and the list's whole height, separators included.
    static func layout(_ items: [PopUpItem]) -> (tops: [CGFloat], height: CGFloat) {
        var y = inset
        var tops: [CGFloat] = []
        for item in items {
            if item.groupTitle != nil { y += groupCaption }
            tops.append(y)
            y += row + (item.endsGroup ? separator : 0)
        }
        return (tops, y + inset - (items.last?.endsGroup == true ? separator : 0))
    }

    static func mostHeight(_ items: [PopUpItem]) -> CGFloat {
        let all = layout(items).height
        let separators = CGFloat(items.filter(\.endsGroup).count) * separator + CGFloat(items.filter { $0.groupTitle != nil }.count) * groupCaption
        return min(all, 2 * inset + separators + row * mostRows)
    }

    /// Width a row's words want, measured in the heavier weight so that a chosen row never needs more.
    @MainActor static func wanted(_ item: PopUpItem) -> (title: CGFloat, trailing: CGFloat) {
        let title = measure(item.title, chosenFont) + (item.inline.map { measure(" · " + $0, detailFont) } ?? 0)
        return (title, item.trailing.map { measure($0, detailFont) } ?? 0)
    }

    /// Room for the words in a row of a list this wide.
    static func room(width: CGFloat) -> CGFloat { width - 2 * inset - check - trailingPadding }

    @MainActor private static var measured: [String: CGFloat] = [:]

    @MainActor static func measure(_ text: String, _ font: NSFont) -> CGFloat {
        let key = "\(font.pointSize)|\(font.fontName)|\(text)"
        if let known = measured[key] { return known }
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        measured[key] = width
        return width
    }
}

/// Where an open list hangs: below the button when it fits there, above when it fits there and not below, else on the
/// side with more room, scrolling. Never beyond the surface's edges (`margin`).
struct PopUpPlacement: Equatable {
    var frame: CGRect
    var upward: Bool

    /// `anchor`: the button, in the surface's coordinates (top left). `wanted`: the list's height without scrolling,
    /// already capped. `room`: the surface. `width`: a list wider than a small button (a sound chip) keeps the button's
    /// right edge; nil: as wide as the button.
    static func make(anchor: CGRect, wanted: CGFloat, room: CGSize, width wantedWidth: CGFloat? = nil) -> PopUpPlacement {
        let margin = PopUpMetrics.margin, gap = PopUpMetrics.gap
        let below = room.height - margin - (anchor.maxY + gap)
        let above = anchor.minY - gap - margin
        let upward = wanted > below && (wanted <= above || above > below)
        let height = max(0, min(wanted, upward ? above : below))
        let width = max(0, min(max(anchor.width, wantedWidth ?? 0), room.width - 2 * margin))
        let left = width > anchor.width ? anchor.maxX - width : anchor.minX
        let x = min(max(left, margin), room.width - margin - width)
        let y = upward ? anchor.minY - gap - height : anchor.maxY + gap
        return PopUpPlacement(frame: CGRect(x: x, y: y, width: width, height: height), upward: upward)
    }
}

/// Type to select: the letters typed within a moment of each other find the first choice that has a name starting
/// with them, without regard to case or accents. A fresh letter looks after the highlighted choice, so that pressing
/// the same letter again steps through the names that start with it.
struct TypeSelect {
    static let pause: TimeInterval = 1
    private(set) var text = ""
    private var last: TimeInterval = -.infinity

    /// Letters are being typed: a space belongs to them ("Bahasa Indonesia").
    func isTyping(at time: TimeInterval) -> Bool { !text.isEmpty && time - last <= Self.pause }

    mutating func type(_ characters: String, at time: TimeInterval, from current: Int, keys: [[String]]) -> Int? {
        if time - last > Self.pause { text = "" }
        last = time
        text += characters
        let typed = Self.fold(text)
        guard !typed.isEmpty, !keys.isEmpty else { return nil }
        let repeated = typed.count > 1 && Set(typed).count == 1
        let wanted = repeated ? String(typed.prefix(1)) : typed
        // One letter (or the same one again) moves on; more letters may stay where they are.
        let start = typed.count == 1 || repeated ? current + 1 : current
        for step in 0 ..< keys.count {
            let index = ((start + step) % keys.count + keys.count) % keys.count
            if keys[index].contains(where: { Self.fold($0).hasPrefix(wanted) }) { return index }
        }
        return nil
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

/// An open list: what the button (which keeps the keyboard) and the list (drawn over the surface) share.
@MainActor
@Observable
final class PopUpSession {
    let owner: String
    var items: [PopUpItem]
    var selected: Int
    /// The row the keyboard and the pointer are on; Return chooses it.
    var highlighted: Int { didSet { tell(\.highlighted, highlighted != oldValue) } }
    /// The button, in the surface's coordinates.
    var anchor: CGRect { didSet { tell(\.anchor, anchor != oldValue) } }
    var room: CGSize { didSet { tell(\.room, room != oldValue) } }
    /// Wider than the button (a sound chip's list); nil: as wide as it.
    let listWidth: CGFloat?
    /// How far the rows are scrolled up.
    var scroll: CGFloat = 0 { didSet { tell(\.scroll, scroll != oldValue) } }
    /// Closed: chosen from, dismissed, or put away with its surface. A list that is still fading out (Reduce Motion
    /// makes it a fade of 0.12 s that can be clicked) chooses nothing more, and its highlight stays where it was.
    private(set) var isOver = false { didSet { tell(\.isOver, isOver != oldValue) } }

    @ObservationIgnored var typing = TypeSelect()
    @ObservationIgnored var onChoose: (Int) -> Void = { _ in }
    @ObservationIgnored var onDismiss: () -> Void = {}
    /// The springs of the surface: moving by keys, and following the pointer.
    @ObservationIgnored var step: Animation?
    @ObservationIgnored var follow: Animation?

    init(owner: String, items: [PopUpItem], selected: Int, anchor: CGRect, room: CGSize, listWidth: CGFloat? = nil) {
        self.owner = owner
        self.listWidth = listWidth
        self.items = items
        self.selected = selected
        highlighted = selected
        self.anchor = anchor
        self.room = room
    }

    /// Told twice, as `SettingsModel` does: observation speaks before the value is stored, and these are written from
    /// AppKit's events.
    private func tell<Value>(_ keyPath: KeyPath<PopUpSession, Value>, _ changed: Bool) {
        if changed { _$observationRegistrar.withMutation(of: self, keyPath: keyPath) {} }
    }

    var layout: (tops: [CGFloat], height: CGFloat) { PopUpMetrics.layout(items) }
    var placement: PopUpPlacement { .make(anchor: anchor, wanted: PopUpMetrics.mostHeight(items), room: room, width: listWidth) }
    var maxScroll: CGFloat { max(0, layout.height - placement.frame.height) }

    /// A row in the list's coordinates before scrolling.
    func rowFrame(_ index: Int) -> CGRect {
        let tops = layout.tops
        guard tops.indices.contains(index) else { return .zero }
        return CGRect(x: PopUpMetrics.inset, y: tops[index], width: placement.frame.width - 2 * PopUpMetrics.inset, height: PopUpMetrics.row)
    }

    /// The row under a point of the list as it is shown (scrolled); nil between rows and outside.
    func row(at point: CGPoint) -> Int? {
        let size = placement.frame.size
        guard point.x >= 0, point.x <= size.width, point.y >= 0, point.y <= size.height else { return nil }
        let y = point.y + scroll
        return layout.tops.firstIndex { y >= $0 && y < $0 + PopUpMetrics.row }
    }

    func scroll(by delta: CGFloat) { scroll = min(maxScroll, max(0, scroll + delta)) }

    /// Scrolls just enough to show a row, or puts it in the middle (when the list opens).
    func reveal(_ index: Int, centred: Bool = false) {
        let frame = rowFrame(index), visible = placement.frame.height
        if centred {
            scroll = min(maxScroll, max(0, frame.midY - visible / 2))
        } else if frame.minY - PopUpMetrics.inset < scroll {
            scroll = max(0, frame.minY - PopUpMetrics.inset)
        } else if frame.maxY + PopUpMetrics.inset > scroll + visible {
            scroll = min(maxScroll, frame.maxY + PopUpMetrics.inset - visible)
        }
    }

    /// The keyboard moves the highlight.
    func highlight(_ index: Int) {
        guard !isOver else { return }
        let index = min(items.count - 1, max(0, index))
        withAnimation(step) {
            highlighted = index
            reveal(index)
        }
    }

    /// The pointer moves the highlight.
    func hover(_ index: Int) {
        guard !isOver, index != highlighted else { return }
        withAnimation(follow) { highlighted = index }
    }

    /// Rows a page holds, for Page Up and Page Down.
    var page: Int { max(1, Int(placement.frame.height / PopUpMetrics.row) - 1) }

    /// Letters typed; true when they found a row.
    @discardableResult
    func type(_ characters: String, at time: TimeInterval) -> Bool {
        guard let index = typing.type(characters, at: time, from: highlighted, keys: items.map(\.keys)) else { return false }
        highlight(index)
        return true
    }

    /// Each of these acts once; after the list is over they do nothing.
    func choose(_ index: Int) {
        guard end() else { return }
        onChoose(index)
    }

    func chooseHighlighted() { choose(highlighted) }

    func dismiss() {
        guard end() else { return }
        onDismiss()
    }

    /// The list is over; false when it was already. Also called when the surface lets go of it (`SurfaceState.popUp`).
    @discardableResult
    func end() -> Bool {
        guard !isOver else { return false }
        isOver = true
        return true
    }

    var summary: String {
        let frame = placement.frame
        return "open \(owner) highlighted=\(highlighted) selected=\(selected) scroll=\(Int(scroll))/\(Int(maxScroll))"
            + " frame=\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))\(placement.upward ? " upward" : "")"
    }
}

/// A glass button that shows the current choice and opens a glass list hanging from it, inside the settings surface.
/// No system menu: the list is our own view (`PopUpLayer`), drawn over the surface. Pointer: click to open, click a
/// row; or press, slide to a row and let go. Keyboard: Space, Return or the arrows open; the arrows, Page Up and Down,
/// Home and End move; letters find a row by its names; Return or Space chooses; Escape, Tab or a click outside closes
/// without a change. VoiceOver: a pop-up button, and while open a list of the choices.
struct GlassPopUp: View {
    @Environment(\.look) private var look
    @Environment(\.surface) private var surface
    var title: String
    var items: [PopUpItem]
    var selected: Int
    /// A smaller button (a sound chip, 28 pt) with tighter sides.
    var buttonHeight: CGFloat = PopUpMetrics.button
    /// The list wider than the button, keeping its right edge (`PopUpPlacement`); nil: as wide as the button.
    var listWidth: CGFloat? = nil
    var select: (Int) -> Void

    @State private var isHovered = false
    @State private var isPressed = false
    @State private var isFocused = false
    @State private var anchor: CGRect = .zero
    /// The list was opened by this press; moving it beyond a few points makes it a slide to a row.
    @State private var slid = false

    private var session: PopUpSession? { surface?.popUp.flatMap { $0.owner == title ? $0 : nil } }

    var body: some View {
        let isOpen = session != nil
        let item = items.indices.contains(selected) ? items[selected] : PopUpItem(title: "", voice: "")
        let shape = RoundedRectangle(cornerRadius: PopUpMetrics.buttonRadius, style: .continuous)
        HStack(spacing: 8) {
            PopUpWords(item: item, isChosen: true, isLit: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.down")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(isHovered || isOpen ? look.label : look.label2)
                .rotationEffect(.degrees(isOpen ? 180 : 0))
                // Reduce Motion: it turns over at once; the rest only fades.
                .animation(look.reduceMotion ? nil : look.swell, value: isOpen)
        }
        .padding(.horizontal, buttonHeight < PopUpMetrics.button ? 9 : 12)
        .frame(maxWidth: .infinity)
        .frame(height: buttonHeight)
        .background(shape.fill(fill(isOpen: isOpen)))
        .overlay(Rim(shape: shape, strength: isHovered || isOpen ? 0.95 : 0.6))
        // Open, its edge takes the accent: the list below belongs to it.
        .overlay(shape.strokeBorder(look.accent.opacity(isOpen ? 0.75 : 0), lineWidth: look.increasedContrast ? 2 : 1.5))
        .glassEffect(.clear, in: shape)
        .scaleEffect(isPressed ? 0.985 : 1)
        .animation(look.swell, value: isPressed)
        .animation(look.fade, value: isHovered)
        .animation(look.surface, value: isOpen)
        .accessibilityHidden(true)
        .overlay { FocusHalo(shape: shape, isOn: isFocused) }
        .overlay {
            PointerSurface(
                voice: ControlVoice(role: .popUpButton, label: title, value: item.voice, isExpanded: isOpen),
                onDown: { _ in
                    isPressed = true
                    slid = false
                    if session == nil { open() }
                },
                onDrag: { press in slide(press) },
                onUp: { press in
                    isPressed = false
                    guard slid, let session else { return }
                    if let row = session.row(at: listPoint(press.point, session)) { session.choose(row) } else if !press.isInside { close() }
                },
                onHover: { isHovered = $0 != nil },
                onKey: key,
                onFocus: { isFocused = $0 },
                onBlur: { close() },
                onActivate: { session == nil ? open() : close() }
            )
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PopUpLayer.space)) } action: { frame in
            anchor = frame
            session?.anchor = frame
        }
        .onChange(of: selected) { session?.selected = selected }
        .holdsKeys(isOpen) { close(animated: false) }
    }

    private func fill(isOpen: Bool) -> Color {
        if look.dark { return .white.opacity(isOpen ? 0.16 : isHovered ? 0.14 : 0.08) }
        return .white.opacity(isOpen ? 0.9 : isHovered ? 0.8 : 0.55)
    }

    private func open() {
        guard let surface, session == nil else { return }
        let next = PopUpSession(owner: title, items: items, selected: selected, anchor: anchor, room: surface.room, listWidth: listWidth)
        next.step = look.settle
        next.follow = look.lensLead
        next.reveal(selected, centred: true)
        let surfaceAnimation = look.surface
        next.onChoose = { [select] index in
            select(index)
            withAnimation(surfaceAnimation) { if surface.popUp === next { surface.popUp = nil } }
        }
        next.onDismiss = { withAnimation(surfaceAnimation) { if surface.popUp === next { surface.popUp = nil } } }
        withAnimation(look.surface) { surface.popUp = next }
    }

    private func close(animated: Bool = true) {
        guard let session else { return }
        if animated { session.dismiss() } else { surface?.popUp = nil }
    }

    /// A point of the button in the list's coordinates.
    private func listPoint(_ point: CGPoint, _ session: PopUpSession) -> CGPoint {
        let list = session.placement.frame
        return CGPoint(x: anchor.minX + point.x - list.minX, y: anchor.minY + point.y - list.minY)
    }

    private func slide(_ press: PointerSurface.Press) {
        guard let session else { return }
        if !press.isInside { slid = true }
        let point = listPoint(press.point, session)
        if let row = session.row(at: point) {
            slid = true
            session.hover(row)
        }
    }

    private func key(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        let time = event.timestamp
        // A held Space or Return does not open, choose and open again in turn, as the key repeats: only its first press
        // acts. (A space among letters being typed is a letter; the arrows repeat as they should.)
        if event.isARepeat, [49, 36, 76].contains(event.keyCode) {
            if event.keyCode == 49, let session, session.typing.isTyping(at: time) { session.type(" ", at: time) }
            return true
        }
        guard let session else {
            switch event.keyCode {
            case 49, 36, 76, 125, 126:
                open()
                return true
            default:
                // A letter or a digit opens the list on the first name that starts with it, and only when one does.
                guard let letters = Self.letters(event, punctuation: false) else { return false }
                var typing = TypeSelect()
                guard let index = typing.type(letters, at: time, from: selected, keys: items.map(\.keys)) else { return true }
                open()
                self.session?.typing = typing
                self.session?.highlight(index)
                return true
            }
        }
        switch event.keyCode {
        // A held Esc closes the list with its press only: its repeats close nothing more (the chrome keeps them anyway while
        // the settings are open; this holds for a host that sends them on).
        case 53: if !event.isARepeat { close() }
        case 125: session.highlight(session.highlighted + 1)
        case 126: session.highlight(session.highlighted - 1)
        case 115: session.highlight(0) // Home
        case 119: session.highlight(session.items.count - 1) // End
        case 116: session.highlight(session.highlighted - session.page) // Page Up
        case 121: session.highlight(session.highlighted + session.page) // Page Down
        case 36, 76: session.chooseHighlighted()
        case 49:
            if session.typing.isTyping(at: time) { session.type(" ", at: time) } else { session.chooseHighlighted() }
        case 123, 124: break // nothing to the sides; the arrows stay with the list
        case 48: return false // Tab moves on, and the list closes as the button loses the keyboard
        default:
            guard let letters = Self.letters(event) else { return false }
            session.type(letters, at: time)
        }
        return true
    }

    /// What a key types, when it types letters or digits (and, in an open list, punctuation: "Português (Brasil)").
    private static func letters(_ event: NSEvent, punctuation: Bool = true) -> String? {
        guard let characters = event.characters, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || punctuation && CharacterSet.punctuationCharacters.contains($0) })
        else { return nil }
        return characters
    }
}

/// A row's words: the title in its own script, then "· inline" quieter.
struct PopUpWords: View {
    @Environment(\.look) private var look
    var item: PopUpItem
    var isChosen: Bool
    var isLit: Bool

    var body: some View {
        HStack(spacing: 0) {
            Text(item.title)
                .font(.system(size: 13, weight: isChosen ? .semibold : .regular))
                .foregroundStyle(isLit ? look.label : look.label2)
                .environment(\.locale, item.locale.map { Locale(identifier: $0) } ?? .current)
            if let inline = item.inline {
                Text(" · " + inline).font(.system(size: 12)).foregroundStyle(look.label3)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }
}

/// Over the whole surface while a list is open: a layer that takes the click outside the list (it closes the list and
/// does nothing else) and the list itself, hanging from its button.
struct PopUpLayer: View {
    nonisolated static let space = "settings.surface"
    @Environment(\.look) private var look
    var state: SurfaceState

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let session = state.popUp {
                // Any button: a right or middle click outside the list closes it too.
                PointerSurface(voice: ControlVoice(role: .unknown, label: ""), isFocusable: false, isAccessible: false,
                               onDown: { _ in session.dismiss() }, onOtherDown: { _ in session.dismiss() }, onScroll: { _ in true })
                    .transition(.identity)
                let placement = session.placement
                // As large as the layer, so that the opening's anchor (the list's edge at the button) is the same
                // point wherever the transition is applied.
                ZStack(alignment: .topLeading) {
                    PopUpList(session: session, size: placement.frame.size)
                        .padding(.leading, placement.frame.minX)
                        .padding(.top, placement.frame.minY)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .transition(opening(placement))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            state.room = size
            state.popUp?.room = size
        }
    }

    /// Reduce Motion: a fade only.
    private func opening(_ placement: PopUpPlacement) -> AnyTransition {
        guard !look.reduceMotion, state.room.width > 0, state.room.height > 0 else { return AnyTransition.opacity }
        let frame = placement.frame
        let anchor = UnitPoint(x: frame.midX / state.room.width, y: (placement.upward ? frame.maxY : frame.minY) / state.room.height)
        return .modifier(active: PopUpOpening(progress: 0, upward: placement.upward, anchor: anchor),
                         identity: PopUpOpening(progress: 1, upward: placement.upward, anchor: anchor))
    }
}

/// The list unrolls from its button: a little shorter and narrower, and clear, until it is there.
private struct PopUpOpening: ViewModifier {
    var progress: CGFloat
    var upward: Bool
    /// The list's edge at the button, in the layer.
    var anchor: UnitPoint

    func body(content: Content) -> some View {
        content
            .scaleEffect(x: 0.97 + 0.03 * progress, y: 0.9 + 0.1 * progress, anchor: anchor)
            .offset(y: (1 - progress) * (upward ? 6 : -6))
            .opacity(Double(progress))
    }
}

/// The open list: glass with a wash of the theme, a hairline after "System", a check on the chosen row, a highlight
/// that glides from row to row, and fading edges where there is more to scroll.
struct PopUpList: View {
    @Environment(\.look) private var look
    var session: PopUpSession
    var size: CGSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PopUpMetrics.radius, style: .continuous)
        let layout = session.layout
        let scroll = session.scroll
        let canScroll = session.maxScroll > 0.5
        ZStack(alignment: .topLeading) {
            highlight(top: session.rowFrame(session.highlighted).minY - scroll)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(session.items.enumerated()), id: \.offset) { index, item in
                    if let group = item.groupTitle {
                        Text(group).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(look.label3)
                            .lineLimit(1).minimumScaleFactor(0.85)
                            .padding(.leading, PopUpMetrics.check).padding(.bottom, 3)
                            .frame(maxWidth: .infinity, alignment: .bottomLeading)
                            .frame(height: PopUpMetrics.groupCaption)
                    }
                    PopUpRow(item: item, isChosen: index == session.selected, isLit: index == session.highlighted)
                        .frame(height: PopUpMetrics.row)
                    if item.endsGroup {
                        Rectangle().fill(look.hairline).frame(height: look.increasedContrast ? 1 : 0.5)
                            .padding(.horizontal, 8)
                            .frame(height: PopUpMetrics.separator)
                    }
                }
            }
            .padding(.horizontal, PopUpMetrics.inset)
            .padding(.top, PopUpMetrics.inset)
            .frame(width: size.width, height: layout.height, alignment: .topLeading)
            .offset(y: -scroll)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(shape)
        .mask {
            // Where there is more, the rows fade out at the edge instead of being cut.
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(canScroll && scroll > 0.5 ? 0 : 1), .black], startPoint: .top, endPoint: .bottom).frame(height: 18)
                Color.black
                LinearGradient(colors: [.black, .black.opacity(canScroll && scroll < session.maxScroll - 0.5 ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 18)
            }
        }
        .background { background(shape) }
        .overlay(Rim(shape: shape, strength: 0.9))
        .compositingGroup()
        .shadow(color: .black.opacity(look.dark ? 0.42 : 0.18), radius: 18, y: 8)
        .accessibilityHidden(true)
        .overlay {
            PointerSurface(
                voice: ControlVoice(role: .list, label: session.owner),
                choices: session.items.indices.map { index in
                    VoiceChoice(label: session.items[index].voice, isSelected: index == session.selected,
                                frame: session.rowFrame(index).offsetBy(dx: 0, dy: -scroll), help: session.items[index].trailing,
                                isHighlighted: !session.isOver && index == session.highlighted)
                },
                isFocusable: false,
                onDrag: { press in if let row = session.row(at: press.point) { session.hover(row) } },
                onUp: { press in if let row = session.row(at: press.point) { session.choose(row) } },
                onHover: { point in if let point, let row = session.row(at: point) { session.hover(row) } },
                onScroll: { event in
                    let lines = event.hasPreciseScrollingDeltas ? 1 : PopUpMetrics.row
                    session.scroll(by: -event.scrollingDeltaY * lines)
                    return true
                },
                onChoose: { session.choose($0) },
                owner: session
            )
        }
    }

    @ViewBuilder
    private func background(_ shape: RoundedRectangle) -> some View {
        // The window's own palette there (it follows the system's appearance), the theme's in the surface.
        let theme = Color(hex: look.base.background)
        if look.reducedTransparency {
            // Solid: nothing of the surface below shows through.
            shape.fill(theme).overlay(shape.fill(look.dark ? Color.white.opacity(0.06) : Color.white.opacity(0.4)))
        } else {
            // Frosted: what lies below in the surface (the switches, the foot) is blurred, not only the desktop, which
            // is all that a glass effect inside the surface could see. Over it enough of the theme that the rows read
            // well even where the blur is thin, and the sheen of the surface's own glass at the top.
            FrostedBackdrop()
                .clipShape(shape)
                .overlay(shape.fill(theme.opacity(look.dark ? 0.8 : 0.78)))
                .overlay(shape.fill(LinearGradient(colors: [.white.opacity(look.dark ? 0.1 : 0.45), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3))))
        }
    }

    private func highlight(top: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: PopUpMetrics.rowRadius, style: .continuous)
        return Animated(top) { y in
            shape.fill(look.accent.opacity(look.dark ? (look.increasedContrast ? 0.42 : 0.3) : (look.increasedContrast ? 0.3 : 0.2)))
                .overlay(Rim(shape: shape, strength: 0.7, isMoving: true))
                .frame(width: max(0, size.width - 2 * PopUpMetrics.inset), height: PopUpMetrics.row)
                .offset(x: PopUpMetrics.inset, y: y)
        }
        .allowsHitTesting(false)
    }
}

/// One row: a check on the chosen one, its words, and the name on the right.
struct PopUpRow: View {
    @Environment(\.look) private var look
    var item: PopUpItem
    var isChosen: Bool
    var isLit: Bool

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(look.accent)
                .opacity(isChosen ? 1 : 0)
                .frame(width: PopUpMetrics.check)
            PopUpWords(item: item, isChosen: isChosen, isLit: isLit || isChosen)
                .layoutPriority(1)
            Spacer(minLength: PopUpMetrics.between)
            if let trailing = item.trailing {
                Text(trailing)
                    .font(.system(size: 12))
                    .foregroundStyle(isLit ? look.label2 : look.label3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(.trailing, PopUpMetrics.trailingPadding)
        .contentShape(Rectangle())
    }
}

/// The system's blur of what lies behind, inside the window: the list's frost.
private struct FrostedBackdrop: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .withinWindow
        view.material = .popover
        view.state = .active
        // Its own rounded edge too: a platform view may not follow a SwiftUI clip.
        let radius = PopUpMetrics.radius, edge = 2 * radius + 1
        let mask = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        view.maskImage = mask
        return view
    }

    func updateNSView(_: NSVisualEffectView, context _: Context) {}
}
