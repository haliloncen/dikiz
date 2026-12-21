import AppKit
import Core
import SwiftUI

/// Diagnostics, from the kit's controls only: what the pane answers in a line, how it is
/// predicted and where its answer ends behind "More", the query (a search field, Return checks it, ⌘F goes there) with All Catalog Types beside it, Rescan and Copy
/// Report with the "assume installed" switch, the registration lines and the summary, then one row per query in a well
/// (`DiagnosticsRows`) and the installed extensions behind a disclosure capsule. A page (`.page`): it scrolls.
struct DiagnosticsSection: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var model: DiagnosticsModel
    var width: CGFloat
    @Environment(\.look) private var look
    @State private var showsInstalled = false
    @State private var showsMore = false

    /// A readable line for the lede (about 90 characters).
    static let ledeWidth: CGFloat = 640
    /// The search field keeps at least this much beside All Catalog Types; narrower, the button shows its symbol alone.
    static let searchLeast: CGFloat = 200
    static let buttonGap: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            lede
            VStack(alignment: .leading, spacing: 10) {
                queryRow
                actionsRow
            }
            VStack(alignment: .leading, spacing: 10) {
                registration
                summary
                if let report = model.report {
                    DiagnosticsRows(rows: report.rows, width: width)
                }
            }
            if let report = model.report {
                installed(report.inventory)
                ForEach(report.inventory.errors, id: \.self) { error in
                    line(L10n.format(.scanFailed, error), symbol: "exclamationmark.triangle", warns: true)
                }
            }
        }
        .frame(width: width, alignment: .topLeading)
        // Families are switched while the section is not shown: the report is built again when it is.
        .onAppear { model.refresh(settings: store.settings) }
        .onChange(of: store.settings) { _, s in model.refresh(settings: s) }
    }

    // MARK: lede and controls

    /// The question and its short answer, with "More" on the title's line: how the answer is predicted and where Dikiz
    /// cannot help (secrets in icons Apple draws). Folded, so that the query and the first results stand in the first
    /// screen (`diagnosticsFirstScreen`).
    private var lede: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                Text(L10n.text(.diagTitle)).font(.system(size: 13, weight: .semibold)).foregroundStyle(look.label)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                DisclosureCapsule(title: L10n.text(.diagMore), voiceLabel: L10n.text(.diagMoreVoice), isOpen: showsMore) {
                    withAnimation(look.fade) { showsMore.toggle() }
                }
            }
            Text(L10n.text(.diagSummary)).font(.system(size: 12.5)).foregroundStyle(look.label2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: Self.ledeWidth, alignment: .leading)
                .tellsWhere(L10n.text(.diagSummary))
            if showsMore {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.text(.diagExplain)).font(.system(size: 12)).foregroundStyle(look.label2)
                        .fixedSize(horizontal: false, vertical: true)
                        .tellsWhere(L10n.text(.diagExplain))
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "lock.trianglebadge.exclamationmark").accessibilityHidden(true)
                        Text(L10n.text(.diagLimits)).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(look.label2)
                    .tellsWhere(L10n.text(.diagLimits))
                }
                .frame(maxWidth: Self.ledeWidth, alignment: .leading)
                .padding(.top, 4)
                .transition(.opacity)
            }
        }
    }

    /// The query and the one action that sets it: All Catalog Types (its symbol alone when the field would be too short).
    private var queryRow: some View {
        let worded = width - Self.wordedWidth(L10n.text(.diagAllCatalog)) - Self.buttonGap >= Self.searchLeast
        return HStack(spacing: Self.buttonGap) {
            GlassSearchField(title: L10n.text(.diagPlaceholder), placeholder: L10n.text(.diagPlaceholder), text: model.query, takesFind: true,
                             set: { model.query = $0 }, submit: { Task { await model.check(settings: store.settings) } })
            GlassButton(title: L10n.text(.diagAllCatalog), symbol: "list.bullet.rectangle", showsTitle: worded) {
                Task { await model.showAllCatalog(settings: store.settings) }
            }
            // Its words before the field's room: the field takes what is left.
            .layoutPriority(1)
        }
    }

    /// Rescan and Copy Report, then the switch at the row's end when it fits there, else on a line of its own.
    private var actionsRow: some View {
        let buttons = HStack(spacing: Self.buttonGap) {
            GlassButton(title: L10n.text(.diagRescan), symbol: "arrow.clockwise", showsTitle: true) {
                Task { await model.scan(settings: store.settings) }
            }
            GlassButton(title: L10n.text(.diagCopy), symbol: "doc.on.doc", isEnabled: model.report != nil, showsTitle: true) { copyReport() }
        }
        let toggle = GlassToggle(title: L10n.text(.diagAssumeInstalled), isOn: model.assumeInstalled) { on in
            model.assumeInstalled = on
            Task { await model.rebuild(settings: store.settings) }
        }
        return Group {
            if Self.actionsFit(width: width) {
                HStack(spacing: Self.buttonGap) {
                    buttons.layoutPriority(1)
                    Spacer(minLength: 16)
                    toggle.fixedSize(horizontal: true, vertical: false)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    buttons
                    toggle
                }
            }
        }
    }

    /// A glass button with its symbol and words (`GlassButton`, `showsTitle`): 13 pt each side, the symbol and 6 pt.
    @MainActor static func wordedWidth(_ title: String) -> CGFloat {
        ceil(SegmentFit.measure([title], size: 12.5)[0]) + 26 + 12 + 6
    }

    /// Rescan, Copy Report and the switch fit on one line.
    @MainActor static func actionsFit(width: CGFloat) -> Bool {
        let buttons = wordedWidth(L10n.text(.diagRescan)) + buttonGap + wordedWidth(L10n.text(.diagCopy))
        let toggle = ceil(SegmentFit.measure([L10n.text(.diagAssumeInstalled)], size: 13, weight: .regular)[0]) + 12 + 48
        // The row's spacing stands on either side of the spacer (16) too.
        return buttons + buttonGap + 16 + buttonGap + toggle <= width
    }

    // MARK: what was found

    @ViewBuilder
    private var registration: some View {
        if model.inventory != nil {
            let ours = model.registeredDikiz
            if ours.isEmpty {
                line(L10n.text(.diagNotRegistered), symbol: "info.circle")
            } else {
                let paths = Set(ours.map { ($0.path as NSString).deletingLastPathComponent.replacingOccurrences(of: "/Contents/PlugIns", with: "") })
                line(L10n.format(.diagRegistered, paths.sorted().joined(separator: ", ")), symbol: "checkmark.seal")
                if let duplicates = model.inventory?.duplicateDikizRegistrations, !duplicates.isEmpty {
                    line(L10n.format(.diagDuplicates, duplicates.keys.sorted().joined(separator: ", ")), symbol: "exclamationmark.triangle", warns: true)
                }
            }
        }
    }

    /// How many claimed points reach Dikiz, and the scan while it runs.
    @ViewBuilder
    private var summary: some View {
        if model.report != nil || model.isWorking {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let report = model.report {
                    let s = report.reachSummary
                    Text(L10n.format(.summaryReach, s.reached, s.claimed)).font(.system(size: 13, weight: .medium)).foregroundStyle(look.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if model.isWorking {
                    HStack(spacing: 6) {
                        BusyMark().accessibilityHidden(true)
                        Text(L10n.text(.scanning)).font(.system(size: 12)).foregroundStyle(look.label2)
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    /// The installed Quick Look extensions behind a capsule, how many were found beside it (the capsule keeps its words
    /// on one line: the count after it may be cut in a narrow column, the capsule never leaves it); a list in a well when
    /// open.
    private func installed(_ inventory: ExtensionInventory) -> some View {
        let found = inventory.extensions.filter { !$0.isVirtual }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                DisclosureCapsule(title: L10n.text(.installedHeader), voiceLabel: L10n.text(.installedHeader) + ", " + L10n.format(.extensionsFound, found),
                                  isOpen: showsInstalled) {
                    withAnimation(look.fade) { showsInstalled.toggle() }
                }
                Text(L10n.format(.extensionsFound, found)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(look.label2)
                    .lineLimit(1).truncationMode(.tail)
            }
            if showsInstalled {
                InstalledExtensionRows(extensions: inventory.extensions)
                    .transition(.opacity)
            }
        }
    }

    private func line(_ text: String, symbol: String, warns: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12.5))
        .foregroundStyle(warns ? look.warning : look.label2)
        .tellsWhere(text)
    }

    /// The report as a Markdown table on the pasteboard (no paths), as before.
    private func copyReport() {
        guard let report = model.report else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report.markdown(), forType: .string)
    }
}
