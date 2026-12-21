import Core
import RenderKit
import SwiftUI

/// Diagnostics' results, drawn by Dikiz instead of a table: one row per query in a well,
/// hairlines between them. A row reads top to bottom: the query, its type and catalog entry, then who answers its preview
/// and its thumbnails, side by side from a 520 pt column, stacked below it, each with a status tag and the reason, and the
/// conflicts. Nothing scrolls sideways: every line is cut in the column (the whole value is the line's help).
struct DiagnosticsRows: View {
    @Environment(\.look) private var look
    var rows: [DiagnosticsRow]
    var width: CGFloat

    static let shape = RoundedRectangle(cornerRadius: DikizStyle.Radius.box + 2, style: .continuous)
    /// From this column width Preview and Thumbnails stand side by side.
    static let twoCells: CGFloat = 520
    static let padding: CGFloat = 14

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                DiagnosticsRowView(row: row, sideBySide: width >= Self.twoCells, isFirst: index == 0)
            }
        }
        .padding(.vertical, 2)
        .frame(width: width, alignment: .leading)
        .background { Well(shape: Self.shape) }
    }

    /// Where the tests find a row and its cells (`tellsWhere`).
    static func rowKey(_ query: String) -> String { "diagnostics.row." + query }
    static func cellKey(_ query: String, _ point: InstalledExtension.Point) -> String { "diagnostics.\(point == .preview ? "preview" : "thumbnail")." + query }
}

private struct DiagnosticsRowView: View {
    @Environment(\.look) private var look
    var row: DiagnosticsRow
    var sideBySide: Bool
    var isFirst: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(row.facts.query).font(.system(size: 12.5, weight: .semibold, design: .monospaced)).foregroundStyle(look.label)
                    .lineLimit(1).layoutPriority(1)
                Text(identity).font(.system(size: 11, design: .monospaced)).foregroundStyle(look.label2)
                    .lineLimit(1).truncationMode(.middle)
                    .help(identity)
                    .accessibilityLabel(identity)
            }
            if sideBySide {
                HStack(alignment: .top, spacing: 18) {
                    PredictionCellView(title: L10n.text(.kindPreview), prediction: row.preview, status: row.previewStatus)
                        .tellsWhere(DiagnosticsRows.cellKey(row.facts.query, .preview))
                    PredictionCellView(title: L10n.text(.kindThumbnail), prediction: row.thumbnail, status: row.thumbnailStatus)
                        .tellsWhere(DiagnosticsRows.cellKey(row.facts.query, .thumbnail))
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    PredictionCellView(title: L10n.text(.kindPreview), prediction: row.preview, status: row.previewStatus)
                        .tellsWhere(DiagnosticsRows.cellKey(row.facts.query, .preview))
                    PredictionCellView(title: L10n.text(.kindThumbnail), prediction: row.thumbnail, status: row.thumbnailStatus)
                        .tellsWhere(DiagnosticsRows.cellKey(row.facts.query, .thumbnail))
                }
            }
            if !row.conflicts.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                    Text(L10n.text(.colConflicts) + ": " + row.conflicts.joined(separator: ", ")).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(look.warning)
            }
        }
        .padding(.horizontal, DiagnosticsRows.padding)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            if !isFirst { Rectangle().fill(look.hairline).frame(height: 0.5).padding(.horizontal, DiagnosticsRows.padding) }
        }
        .tellsWhere(DiagnosticsRows.rowKey(row.facts.query))
        .accessibilityElement(children: .combine)
    }

    /// The type the query resolves to and its catalog entry; after install, the type it has today.
    private var identity: String {
        var parts = [row.facts.identifier, row.facts.entryID ?? "-"]
        if row.facts.assumedImport { parts.append(L10n.text(.afterInstall) + ": " + row.facts.systemIdentifier) }
        return parts.joined(separator: " · ")
    }
}

/// Who answers one point (preview or thumbnails) for a query: the extension, the status as a tag, the reason.
struct PredictionCellView: View {
    @Environment(\.look) private var look
    var title: String
    var prediction: QuickLookPredictor.Prediction
    var status: DiagnosticsRow.Status

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(look.label2).lineLimit(1)
            // The extension's whole name, on two lines when it needs them; the tag after its first line.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(tint).accessibilityHidden(true)
                Text(DiagnosticsReport.winnerText(prediction)).font(.system(size: 12.5)).foregroundStyle(look.label)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                TagCapsule(title: tag, tone: tone)
            }
            Text(L10n.reason(prediction.reason)).font(.system(size: 11.5)).foregroundStyle(look.label2)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(DiagnosticsReport.statusText(status, prediction))
        .accessibilityElement(children: .combine)
    }

    /// A short word for the tag; the whole sentence is the cell's help.
    private var tag: String {
        switch status {
        case .ours: L10n.text(.statusOurs)
        case .off: L10n.text(.statusOff)
        case .lost: L10n.text(.statusLostTag)
        case .conflict: L10n.text(.statusConflictTag)
        case .notClaimed: L10n.text(.statusNotClaimed)
        }
    }

    private var symbol: String {
        switch status {
        case .ours: "checkmark.circle.fill"
        case .off: "pause.circle"
        case .lost: "xmark.circle"
        case .conflict: "exclamationmark.triangle.fill"
        case .notClaimed: "minus.circle"
        }
    }

    /// Ours in the accent, a conflict warns, lost is a problem, the rest is quiet.
    private var tone: TagCapsule.Tone {
        switch status {
        case .ours: .accent
        case .off, .notClaimed: .quiet
        case .lost: .bad
        case .conflict: .warning
        }
    }

    private var tint: Color {
        switch tone {
        case .accent: look.accentText
        case .warning: look.warning
        case .bad: look.badText
        case .good: look.goodText
        case .quiet: look.label2
        }
    }
}

/// The installed Quick Look extensions in a well: the name and the kind, then who made it, its state and how many types
/// it claims, then its path.
struct InstalledExtensionRows: View {
    @Environment(\.look) private var look
    var extensions: [InstalledExtension]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(extensions.enumerated()), id: \.element.id) { index, ext in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(ext.displayName).font(.system(size: 13)).foregroundStyle(look.label).lineLimit(1).truncationMode(.tail)
                        TagCapsule(title: ext.point == .preview ? L10n.text(.kindPreview) : L10n.text(.kindThumbnail))
                        Spacer(minLength: 8)
                        Text([L10n.owner(ext.owner), DiagnosticsReport.stateText(ext), L10n.format(.typeCount, ext.supportedTypes.count)].joined(separator: " · "))
                            .font(.system(size: 11.5).monospacedDigit()).foregroundStyle(look.label2).lineLimit(1)
                    }
                    Text(ext.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(look.label2)
                        .lineLimit(1).truncationMode(.middle)
                        .help(ext.path)
                }
                .padding(.horizontal, DiagnosticsRows.padding)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) {
                    if index > 0 { Rectangle().fill(look.hairline).frame(height: 0.5).padding(.horizontal, DiagnosticsRows.padding) }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 2)
        .background { Well(shape: DiagnosticsRows.shape) }
    }
}
