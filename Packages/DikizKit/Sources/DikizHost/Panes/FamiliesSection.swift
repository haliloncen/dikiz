import Core
import SwiftUI

/// Families, from the kit's controls only: what the switches do, with Turn All On and Turn
/// All Off beside it, then one row per family straight on the wash, split by hairlines: its name with Preview and
/// Thumbnails tags, what it shows, how many types and a sample of their extensions, and its switch. From a 700 pt column
/// the rows stand in two columns, the first half of the families on the left.
struct FamiliesSection: View {
    @ObservedObject var store: SettingsStore
    var width: CGFloat
    @Environment(\.look) private var look

    /// From this column width the rows stand in two columns.
    static let twoColumns: CGFloat = 700
    /// Between the two columns.
    static let gap: CGFloat = 28
    /// The families in their order (`FamilyCatalog.order`); the catalog is the app's own, made once.
    static let families = FamilyCatalog.all()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            intro
            rows
        }
        .frame(width: width, alignment: .topLeading)
    }

    // MARK: the intro

    /// The intro on one line with the two buttons at its end; where they do not fit beside it, the buttons go under it.
    private var intro: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    introLine.fixedSize()
                    Spacer(minLength: 0)
                    turnAll
                }
                VStack(alignment: .leading, spacing: 10) {
                    introLine.fixedSize(horizontal: false, vertical: true)
                    turnAll
                }
            }
            Text(L10n.text(.familiesExplain))
                .font(.system(size: 12.5))
                .foregroundStyle(look.label2)
                .fixedSize(horizontal: false, vertical: true)
                .tellsWhere(L10n.text(.familiesExplain))
        }
    }

    private var introLine: some View {
        Text(L10n.text(.familiesIntro))
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(look.label)
            .accessibilityAddTraits(.isHeader)
            .tellsWhere(L10n.text(.familiesIntro))
    }

    private var turnAll: some View {
        HStack(spacing: 8) {
            GlassButton(title: L10n.text(.turnAllOn), height: 24, showsTitle: true) { store.setAllFamilies(enabled: true) }
            GlassButton(title: L10n.text(.turnAllOff), height: 24, showsTitle: true) { store.setAllFamilies(enabled: false) }
        }
    }

    // MARK: the rows

    /// One column of rows, or two from `twoColumns` on. Two columns are a grid, so that a row and its neighbour start on
    /// the same line and the hairlines run through; each column is read top to bottom, the left one first.
    @ViewBuilder private var rows: some View {
        let all = Self.families
        if width >= Self.twoColumns {
            let half = Self.half(width)
            let split = Self.split(all.count)
            Grid(alignment: .topLeading, horizontalSpacing: Self.gap, verticalSpacing: 0) {
                ForEach(0 ..< split, id: \.self) { i in
                    GridRow {
                        cell(all[i], first: i == 0)
                            .frame(width: half, alignment: .leading)
                            .environment(\.readingGroup, .leftColumn)
                        if split + i < all.count {
                            cell(all[split + i], first: i == 0)
                                .frame(width: half, alignment: .leading)
                                .environment(\.readingGroup, .rightColumn)
                        } else {
                            Color.clear.frame(width: half, height: 0)
                        }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(all.enumerated()), id: \.element.id) { i, family in
                    cell(family, first: i == 0)
                }
            }
        }
    }

    /// A row with the hairline above it (none above the first).
    private func cell(_ family: ToggleFamily, first: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !first { Rectangle().fill(look.hairline).frame(height: 0.5) }
            row(family)
        }
    }

    private func row(_ family: ToggleFamily) -> some View {
        let title = L10n.familyTitle(family.key)
        let info = L10n.familyInfo(family.key)
        let types = Self.typesLine(family)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                // The tags after the name on its line; where the name would then need a second line, they go under it,
                // so the name keeps the row's width. Up to two lines, never an ellipsis or a cut word
                // (`familiesFitTheColumn`).
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        name(title, isOn: store.isFamilyEnabled(family.key)).fixedSize()
                        tags(family)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        name(title, isOn: store.isFamilyEnabled(family.key)).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) { tags(family) }
                    }
                }
                Text(info)
                    .font(.system(size: 11.5))
                    .foregroundStyle(look.label2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(types)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(look.label2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(types)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // The switch says it all to VoiceOver: the family's name, and as its help what it shows and its types.
            .accessibilityHidden(true)
            GlassToggle(title: title, help: info + " " + types, showsTitle: false, isOn: store.isFamilyEnabled(family.key)) { on in
                store.setFamily(family.key, enabled: on)
            }
        }
        .padding(.vertical, 10)
    }

    /// The family's name: quieter while the family is off.
    private func name(_ title: String, isOn: Bool) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isOn ? look.label : look.label2)
            .tellsWhere(title)
    }

    @ViewBuilder private func tags(_ family: ToggleFamily) -> some View {
        if family.hasPreview { TagCapsule(title: L10n.text(.kindPreview)) }
        if family.hasThumbnail { TagCapsule(title: L10n.text(.kindThumbnail)) }
    }

    // MARK: sums

    /// Half of a two-column grid, whole points.
    static func half(_ width: CGFloat) -> CGFloat { ((width - gap) / 2).rounded(.down) }

    /// How many families stand in the left column: the first half, the larger one when they are odd.
    static func split(_ count: Int) -> Int { (count + 1) / 2 }

    /// "41 types · .js .mjs .cjs …": how many types the family's extensions draw ("1 type" for one), and a sample of
    /// their extensions; the count alone for a family without extensions (folders).
    static func typesLine(_ family: ToggleFamily) -> String {
        let count = L10n.format(family.typeCount == 1 ? .typeCountOne : .typeCount, family.typeCount)
        return family.sampleExtensions.isEmpty ? count : count + " · " + family.sampleExtensions.joined(separator: " ")
    }
}
