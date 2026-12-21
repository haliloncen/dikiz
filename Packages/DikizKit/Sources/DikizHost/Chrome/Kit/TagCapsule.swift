import SwiftUI

/// A small display-only capsule that names a kind or a state ("Preview", "Thumbnails", "Dikiz", "lost to …"): words in a
/// quiet capsule on the wash, in the kit's look. Not a control: no pointer, no focus; VoiceOver reads its words with
/// the row they stand in. `tone` colours the words for a state that needs attention (the warning, the accent), in the
/// tones made for words (`Look.accentText`: 4.5:1, 7:1 under Increase Contrast).
struct TagCapsule: View {
    enum Tone { case quiet, accent, warning, good, bad }

    @Environment(\.look) private var look
    var title: String
    var symbol: String? = nil
    var tone = Tone.quiet

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
            Text(title).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(words)
        .padding(.horizontal, 7)
        .frame(height: 18)
        .background(Capsule().fill(look.capsuleFill(hovered: false)))
        .overlay(Capsule().strokeBorder(look.capsuleEdge, lineWidth: 0.5))
        .overlay(Rim(shape: Capsule(), strength: 0.45))
    }

    private var words: Color {
        switch tone {
        case .quiet: look.label2
        case .accent: look.accentText
        case .warning: look.warning
        case .good: look.goodText
        case .bad: look.badText
        }
    }
}
