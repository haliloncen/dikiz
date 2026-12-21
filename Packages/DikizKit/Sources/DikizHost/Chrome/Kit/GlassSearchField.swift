import AppKit
import SwiftUI

/// A search field in the kit's look: a borderless AppKit text field in a sunken capsule,
/// a magnifier before it and a clear button after it while it has text. Return runs `submit`; Escape clears the text,
/// then leaves the field, once per press (a held key's repeats are ignored); ⌘F brings the keyboard here while the field
/// is shown when `takesFind` (`SurfaceState.findField`). The text field is one of the window's Tab stops in reading
/// order (`SettingsKeyBlock`); the clear button is not, as in a system search field.
struct GlassSearchField: View {
    @Environment(\.look) private var look
    /// What VoiceOver calls the field.
    var title: String
    var placeholder: String
    var text: String
    var height: CGFloat = 30
    /// ⌘F focuses this field while it is shown (one per section).
    var takesFind = false
    var set: (String) -> Void
    var submit: () -> Void

    @State private var isEditing = false
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isEditing || isHovered ? look.label : look.label2)
                .accessibilityHidden(true)
            SearchFieldHost(title: title, placeholder: placeholder, text: text, look: look, takesFind: takesFind,
                            set: set, submit: submit, editing: { isEditing = $0 })
                .frame(maxWidth: .infinity)
            if !text.isEmpty {
                ClearButton(title: L10n.text(.clearSearch)) { set("") }
                    .transition(.opacity)
            }
        }
        .padding(.leading, 11)
        .padding(.trailing, text.isEmpty ? 11 : 6)
        .frame(height: height)
        .background { Well(shape: Capsule()) }
        // A text field shows its ring whenever it is being typed in, from a click too, as the system's do.
        .overlay { FocusHalo(shape: Capsule(), isOn: isEditing) }
        .animation(look.fade, value: text.isEmpty)
        .onHover { over in withAnimation(look.fade) { isHovered = over } }
    }
}

/// The clear button: a symbol the pointer presses, not a Tab stop (Escape clears from the keyboard). VoiceOver can press it.
private struct ClearButton: View {
    @Environment(\.look) private var look
    var title: String
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Image(systemName: "xmark.circle.fill")
            .font(.system(size: 13))
            .foregroundStyle(isHovered ? look.label : look.label3)
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)
            .overlay {
                PointerSurface(
                    voice: ControlVoice(role: .button, label: title),
                    isFocusable: false,
                    onUp: { press in if press.isInside { action() } },
                    onHover: { point in withAnimation(look.fade) { isHovered = point != nil } },
                    onActivate: action
                )
            }
    }
}

/// The AppKit side of the field.
private struct SearchFieldHost: NSViewRepresentable {
    var title: String
    var placeholder: String
    var text: String
    var look: Look
    var takesFind: Bool
    var set: (String) -> Void
    var submit: () -> Void
    var editing: (Bool) -> Void

    func makeNSView(context: Context) -> SearchFieldBlock {
        let block = SearchFieldBlock()
        update(block, context: context)
        return block
    }

    func updateNSView(_ block: SearchFieldBlock, context: Context) { update(block, context: context) }

    private func update(_ block: SearchFieldBlock, context: Context) {
        block.readingGroup = context.environment.readingGroup
        block.set = set
        block.submit = submit
        block.editing = editing
        block.apply(look: look, title: title, placeholder: placeholder)
        // The model may change the text (All Catalog Types empties it); typing is not undone by an update that carries
        // the same words.
        if block.field.stringValue != text { block.field.stringValue = text }
        let surface = context.environment.surface
        if takesFind, let surface {
            block.surface = surface
            surface.findField = { [weak block] in block?.focusField() }
        }
    }

    static func dismantleNSView(_ block: SearchFieldBlock, coordinator _: ()) {
        block.surface?.findField = nil
        block.surface = nil
    }
}

/// Holds the text field. Tab and Shift-Tab from it go on in the window's reading order; Return, Escape and the text go to
/// the SwiftUI side.
final class SearchFieldBlock: NSView, SettingsKeyBlock, NSTextFieldDelegate {
    let field = SearchTextField()
    var readingGroup = ReadingGroup.pane
    var set: (String) -> Void = { _ in }
    var submit: () -> Void = {}
    var editing: (Bool) -> Void = { _ in }
    /// The window's shared state, while this field is the one ⌘F brings the keyboard to.
    weak var surface: SurfaceState?
    private var applied: (look: Look, title: String, placeholder: String)?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 200, height: 22))
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.isBezeled = false
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.font = .systemFont(ofSize: 13)
        field.delegate = self
        field.onFocus = { [weak self] in self?.editing(true) }
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func isAccessibilityElement() -> Bool { false }

    override func layout() {
        super.layout()
        let height = ceil(field.intrinsicContentSize.height)
        field.frame = CGRect(x: 0, y: ((bounds.height - height) / 2).rounded(), width: bounds.width, height: height)
    }

    var keyViews: [NSView] { [field] }

    /// ⌘F: the keyboard to the field, its words selected so that typing replaces them.
    func focusField() {
        guard let window else { return }
        if field.currentEditor() == nil { window.makeFirstResponder(field) }
        field.currentEditor()?.selectAll(nil)
        field.scrollToVisible(field.bounds.insetBy(dx: 0, dy: -24))
    }

    func apply(look: Look, title: String, placeholder: String) {
        if let applied, applied.look == look, applied.title == title, applied.placeholder == placeholder { return }
        applied = (look, title, placeholder)
        appearance = NSAppearance(named: look.dark ? .darkAqua : .aqua)
        field.textColor = NSColor(white: look.dark ? 1 : 0, alpha: look.dark ? 0.95 : 0.88)
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor(white: look.dark ? 1 : 0, alpha: look.label3Opacity),
        ])
        field.setAccessibilityLabel(title)
        field.setAccessibilityPlaceholderValue(placeholder)
    }

    // MARK: NSTextFieldDelegate

    func controlTextDidChange(_: Notification) { set(field.stringValue) }

    func controlTextDidEndEditing(_: Notification) { editing(false) }

    func control(_: NSControl, textView _: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            submit()
            return true
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            enclosingHost?.moveFocus(from: field, backwards: selector == #selector(NSResponder.insertBacktab(_:)))
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            escape()
            return true
        default:
            return false
        }
    }

    /// Escape, once per press: the words go, then the keyboard leaves the field (to the window, where a further Escape
    /// is swallowed).
    func escape() {
        if let event = KeyboardFocus.currentEvent(), event.type == .keyDown, event.isARepeat { return }
        if !field.stringValue.isEmpty {
            field.stringValue = ""
            set("")
        } else {
            window?.makeFirstResponder(nil)
        }
    }

    private var enclosingHost: (any SettingsControlHost)? {
        var view: NSView? = superview
        while let next = view, !(next is any SettingsControlHost) { view = next.superview }
        return view as? any SettingsControlHost
    }
}

/// The text field: tells when it takes the keyboard (a click, Tab, ⌘F), which a text field's delegate does not.
final class SearchTextField: NSTextField {
    var onFocus: () -> Void = {}

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        onFocus()
        return true
    }
}
