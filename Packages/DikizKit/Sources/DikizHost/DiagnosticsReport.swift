import Core
import Foundation

/// One checked type: what the system resolves, what our catalog routes, who wins.
public struct DiagnosticsRow: Identifiable, Hashable, Sendable {
    public enum Status: String, Sendable {
        /// Our appex is the predicted winner.
        case ours
        /// Ours, but the family is switched off in settings (the appex declines).
        case off
        /// Our catalog claims it but another extension (or no extension) wins.
        case lost
        /// Several non-Apple extensions claim it equally.
        case conflict
        /// Our catalog does not route this point.
        case notClaimed
    }

    public let facts: TypeFacts
    public let preview: QuickLookPredictor.Prediction
    public let thumbnail: QuickLookPredictor.Prediction
    public let previewStatus: Status
    public let thumbnailStatus: Status
    public var id: String { facts.query }

    public var conflicts: [String] {
        var names: [String] = []
        for c in preview.conflicts + thumbnail.conflicts where !names.contains(c.ext.displayName) {
            names.append(c.ext.displayName)
        }
        return names
    }
}

public struct DiagnosticsReport: Sendable {
    public let rows: [DiagnosticsRow]
    public let inventory: ExtensionInventory
    public let assumeInstalled: Bool

    public static func make(queries: [String], inventory: ExtensionInventory, oracle: TypeOracle,
                            imports: [ImportedType], settings: SharedSettings, assumeInstalled: Bool,
                            virtualDikiz: [InstalledExtension]) -> DiagnosticsReport {
        let inv = assumeInstalled ? inventory.with(virtualDikiz: virtualDikiz) : inventory
        let o = assumeInstalled ? oracle.including(imports) : oracle
        var seen = Set<String>()
        var rows: [DiagnosticsRow] = []
        for raw in queries {
            let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty, seen.insert(q.lowercased()).inserted else { continue }
            let facts = TypeFacts.resolve(q, oracle: o, imports: imports, substituteImports: assumeInstalled)
            let p = QuickLookPredictor.preview(for: facts, extensions: inv.extensions, oracle: o)
            let t = QuickLookPredictor.thumbnail(for: facts, extensions: inv.extensions, oracle: o)
            rows.append(DiagnosticsRow(
                facts: facts, preview: p, thumbnail: t,
                previewStatus: status(p, routed: claimed(facts.previewAppex, facts, inv.extensions, o), settings: settings),
                thumbnailStatus: status(t, routed: claimed(facts.thumbnailAppex, facts, inv.extensions, o), settings: settings)))
        }
        return DiagnosticsReport(rows: rows, inventory: inv, assumeInstalled: assumeInstalled)
    }

    /// The routed appex if it really claims this type (its Info.plist claims, e.g. thumbnail
    /// exclusions such as .ts videos); nil when it does not. Unknown appexes keep the routing.
    static func claimed(_ routed: String?, _ f: TypeFacts, _ exts: [InstalledExtension], _ o: TypeOracle) -> String? {
        guard let routed, let appex = Appex(rawValue: routed) else { return routed }
        let ours = exts.filter { $0.bundleID == appex.bundleIdentifier }
        guard !ours.isEmpty else { return routed }
        let ids = Set([f.identifier, f.systemIdentifier])
        let claims = ours.flatMap(\.supportedTypes)
        let conforms = o.conformanceTest(for: f.identifier)
        let hit = claims.contains { c in
            ids.contains(c) || (!f.isDynamic && !c.hasPrefix("dyn.") && !QuickLookPredictor.catchAllTypes.contains(c) && conforms(c))
        }
        return hit ? routed : nil
    }

    /// `routed`: the appex the catalog routes this point to (see `claimed`). A point the catalog
    /// leaves out on purpose (no thumbnail for key files, archives) never counts as ours, with one
    /// exception: PlainPreview is the catch-all for files that are exactly public.data, whatever
    /// the catalog says about their name (Dockerfile, id_rsa).
    static func status(_ p: QuickLookPredictor.Prediction, routed: String?, settings: SharedSettings) -> DiagnosticsRow.Status {
        guard p.dikizWins, let w = p.winner else { return routed == nil ? .notClaimed : .lost }
        let appex = Appex.allCases.first { $0.bundleIdentifier == w.ext.bundleID }
        let isCatchAll = appex == .plainPreview && w.claim == "public.data"
        guard routed != nil || isCatchAll else { return .notClaimed }
        if p.reason == .tie { return .conflict }
        if let appex, !settings.isEnabled(appex) { return .off }
        return .ours
    }

    /// Claimed points that reach Dikiz / all claimed points.
    public var reachSummary: (reached: Int, claimed: Int) {
        var reached = 0, claimed = 0
        for r in rows {
            for s in [r.previewStatus, r.thumbnailStatus] where s != .notClaimed {
                claimed += 1
                if s == .ours || s == .off { reached += 1 }
            }
        }
        return (reached, claimed)
    }

    // MARK: - Text

    public static func winnerText(_ p: QuickLookPredictor.Prediction) -> String {
        if let w = p.winner {
            var name = w.ext.displayName
            if w.ext.isVirtual { name += " (\(L10n.text(.afterInstall)))" }
            return name
        }
        if p.reason == .builtIn || p.appleWins { return L10n.text(.winnerBuiltIn) }
        return p.point == .preview ? L10n.text(.winnerGenericPreview) : L10n.text(.winnerSystemIcon)
    }

    public static func statusText(_ s: DiagnosticsRow.Status, _ p: QuickLookPredictor.Prediction) -> String {
        switch s {
        case .ours: return L10n.text(.statusOurs)
        case .off: return L10n.text(.statusOff)
        case .lost: return L10n.format(.statusLost, winnerText(p))
        case .conflict: return L10n.text(.statusConflict)
        case .notClaimed: return L10n.text(.statusNotClaimed)
        }
    }

    /// Markdown table for "Copy Report" (paths are not included).
    public func markdown() -> String {
        var out = "# \(L10n.text(.diagTitle))\n\n"
        let (reached, claimed) = reachSummary
        out += L10n.format(.summaryReach, reached, claimed) + "\n\n"
        out += "| \(L10n.text(.colQuery)) | \(L10n.text(.colUTI)) | \(L10n.text(.colCatalog)) | \(L10n.text(.kindPreview)) | \(L10n.text(.kindThumbnail)) | \(L10n.text(.colConflicts)) |\n"
        out += "|---|---|---|---|---|---|\n"
        for r in rows {
            var uti = r.facts.identifier
            if r.facts.assumedImport { uti += " (\(L10n.text(.afterInstall)); now \(r.facts.systemIdentifier))" }
            let entry = r.facts.entryID ?? "-"
            let p = "\(Self.winnerText(r.preview)) · \(L10n.reason(r.preview.reason)) · \(Self.statusText(r.previewStatus, r.preview))"
            let t = "\(Self.winnerText(r.thumbnail)) · \(L10n.reason(r.thumbnail.reason)) · \(Self.statusText(r.thumbnailStatus, r.thumbnail))"
            let c = r.conflicts.isEmpty ? "-" : r.conflicts.joined(separator: ", ")
            out += "| \(cell(r.facts.query)) | \(cell(uti)) | \(cell(entry)) | \(cell(p)) | \(cell(t)) | \(cell(c)) |\n"
        }
        out += "\n## \(L10n.text(.installedHeader))\n\n"
        out += "| \(L10n.text(.colName)) | \(L10n.text(.colKind)) | \(L10n.text(.colOwner)) | \(L10n.text(.colState)) | \(L10n.text(.colTypes)) |\n|---|---|---|---|---|\n"
        for e in inventory.extensions {
            let kind = e.point == .preview ? L10n.text(.kindPreview) : L10n.text(.kindThumbnail)
            out += "| \(cell(e.displayName)) (\(cell(e.bundleID))) | \(kind) | \(L10n.owner(e.owner)) | \(Self.stateText(e)) | \(e.supportedTypes.count) |\n"
        }
        return out
    }

    public static func stateText(_ e: InstalledExtension) -> String {
        if e.isVirtual { return L10n.text(.stateNotRegistered) }
        if e.election == .superseded { return L10n.text(.stateSuperseded) }
        return e.isActive ? L10n.text(.stateOn) : L10n.text(.stateOff)
    }

    func cell(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
}
