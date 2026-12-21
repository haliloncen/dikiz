import SwiftUI

/// About's Updates group (docs/updates.md), from the kit's controls only: the switch for Sparkle's daily check with what
/// it does and what it never sends, Check Now with when Dikiz last looked beside it. Only a copy with an updater has it:
/// debug builds, test runs and `--no-updates` show nothing (`UpdateState.isEnabled`).
struct UpdatesGroup: View {
    @ObservedObject var updates: UpdatesModel
    @Environment(\.look) private var look

    var body: some View {
        let state = updates.state
        VStack(alignment: .leading, spacing: 12) {
            Caption(text: L10n.text(.updatesHeader))
            GlassToggle(title: L10n.text(.updatesAutomatic), detail: L10n.text(.updatesAutomaticFootnote), isOn: state.automaticChecks) { on in
                updates.setAutomaticChecks(on)
            }
            HStack(alignment: .center, spacing: 10) {
                GlassButton(title: L10n.text(.updatesCheckNow), symbol: "arrow.triangle.2.circlepath",
                            isEnabled: state.canCheck && !state.isChecking, showsTitle: true) {
                    updates.checkNow()
                }
                .fixedSize()
                if state.isChecking { BusyMark().accessibilityHidden(true) }
                let line = updates.statusLine()
                Text(line).font(.system(size: 12.5)).foregroundStyle(look.label2).fixedSize(horizontal: false, vertical: true)
                    .tellsWhere(line)
            }
        }
    }
}
