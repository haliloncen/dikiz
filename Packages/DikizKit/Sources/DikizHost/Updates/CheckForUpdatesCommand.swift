import SwiftUI

/// "Check for Updates…" in the app menu, under About: only in a copy with an updater, dimmed while a check runs.
public struct CheckForUpdatesCommand: View {
    @ObservedObject var updates: UpdatesModel

    public init(updates: UpdatesModel) { self.updates = updates }

    public var body: some View {
        if updates.state.isEnabled {
            Button(L10n.text(.checkForUpdatesMenu)) { updates.checkNow() }
                .disabled(!updates.state.canCheck)
        }
    }
}
