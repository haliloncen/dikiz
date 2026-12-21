import Foundation

/// Predicts which extension Quick Look picks for a type, from the claims of the installed extensions and
/// Apple's rules measured on macOS 27.3 (`AppleQuickLookLists`). It is a prediction: the system offers no
/// API that answers this question.
///
/// Previews, first rule that applies:
/// 1. `internallyClaimedTypes` (exact type): Quick Look's own viewer, no extension is asked.
/// 2. `externalGeneratorsPreferred` (json, xml, plist, markdown): another app's exact claim wins.
/// 3. An exact claim by an Apple extension (Hydra: STL/OBJ/PLY unless ignored with pluginkit) or by
///    Apple's built-in text generator (.odt): Apple.
/// 4. Other apps' exact claims; two different apps are a tie.
/// 5. Apple's claim on a supertype.
/// Other apps' claims on a supertype (public.source-code, public.script) are never used.
///
/// Thumbnails follow the same order, except that dyn.* and public.data files reach no extension, other
/// apps may not register types with a forbidden filename extension (keys, certificates, databases), and
/// the thumbnail agent ignores pluginkit elections for Apple's extensions (Hydra keeps STL/OBJ/PLY).
/// The answer is that of a fresh thumbnail agent: a running agent keeps the provider it once chose for a
/// type until it is restarted (`QuickLookRefresh`).
public enum QuickLookPredictor {
    public enum Reason: String, Sendable, CaseIterable {
        /// Another app's exact claim, or Apple's claim on a supertype when nobody claims the exact type.
        case mostSpecific
        /// Several non-Apple extensions claim the type exactly: the system's choice is undefined.
        case tie
        /// Quick Look handles the exact type itself and asks no extension (`internallyClaimedTypes`).
        case appleInternal
        /// Quick Look prefers other apps' extensions for this type (`externalGeneratorsPreferred`).
        case externalPreferred
        /// An Apple extension (or Apple's built-in text generator) claims the very same type; Apple wins the tie.
        case appleExactClaim
        /// Another app claims the type only through a supertype, which Quick Look never uses.
        case supertypeOnly
        /// The thumbnail agent refuses other apps' thumbnails for this filename extension.
        case forbiddenThumbnailExtension
        /// Measured on macOS 27.3: the thumbnail agent ignores dyn.* claims; undeclared extensions keep the icon.
        case dynamicNoThumbnail
        /// Measured on macOS 27.3: files whose type is just public.data are never sent to thumbnail extensions.
        case genericNoThumbnail
        /// No extension claims a declared type: macOS uses its own viewer or icon (PDF, images, Office).
        /// Those built-in generators are not extensions, so they never show up as candidates.
        case builtIn
        /// Measured on macOS 27.3: catch-all public.data claims never reach dyn.* files.
        case noClaim
    }

    /// Root types nearly everything conforms to. Measured on macOS 27.3, they match only files whose type is
    /// exactly that (extensionless files): a PDF never reaches a public.data claim.
    static let catchAllTypes: Set<String> = ["public.data", "public.item", "public.content"]

    public struct Candidate: Hashable, Sendable {
        public let ext: InstalledExtension
        /// The most specific of its claims that matches the type.
        public let claim: String
    }

    public struct Prediction: Hashable, Sendable {
        public let point: InstalledExtension.Point
        public let winner: Candidate?
        public let reason: Reason
        /// Every extension whose claim Quick Look would consider (Apple's exact or supertype claims, other
        /// apps' exact claims), winner included, most specific first.
        public let candidates: [Candidate]

        /// Other non-Apple extensions that also claim this type (shown as conflicts).
        public var conflicts: [Candidate] {
            candidates.filter { $0.ext.owner == .thirdParty && $0 != winner }
        }
        public var dikizWins: Bool { winner?.ext.owner == .dikiz }
        /// Apple draws it: an Apple extension won, or Quick Look's built-in viewer.
        public var appleWins: Bool {
            winner?.ext.owner == .apple || (winner == nil && (reason == .appleInternal || reason == .appleExactClaim))
        }
    }

    public static func preview(for t: TypeFacts, extensions: [InstalledExtension], oracle: TypeOracle,
                               lists: AppleQuickLookLists = .current) -> Prediction {
        let all = candidates(for: t, point: .preview, extensions: extensions, oracle: oracle, allowDyn: true)
        return decide(t, point: .preview, all: all, lists: lists, oracle: oracle)
    }

    public static func thumbnail(for t: TypeFacts, extensions: [InstalledExtension], oracle: TypeOracle,
                                 lists: AppleQuickLookLists = .current) -> Prediction {
        if t.isDynamic {
            let cands = candidates(for: t, point: .thumbnail, extensions: extensions, oracle: oracle, allowDyn: true)
            return Prediction(point: .thumbnail, winner: nil, reason: .dynamicNoThumbnail, candidates: cands)
        }
        if catchAllTypes.contains(t.identifier) {
            return Prediction(point: .thumbnail, winner: nil, reason: .genericNoThumbnail, candidates: [])
        }
        var all = candidates(for: t, point: .thumbnail, extensions: extensions, oracle: oracle, allowDyn: false)
        var refused = false
        if forbidsThirdPartyThumbnail(t, lists: lists, oracle: oracle), all.contains(where: { $0.ext.owner != .apple }) {
            refused = true
            all = all.filter { $0.ext.owner == .apple }
        }
        let p = decide(t, point: .thumbnail, all: all, lists: lists, oracle: oracle)
        guard refused, p.reason != .appleInternal else { return p }
        return Prediction(point: .thumbnail, winner: p.winner, reason: .forbiddenThumbnailExtension, candidates: p.candidates)
    }

    /// The thumbnail agent checks the filename extensions of every type a non-Apple extension claims.
    static func forbidsThirdPartyThumbnail(_ t: TypeFacts, lists: AppleQuickLookLists, oracle: TypeOracle) -> Bool {
        if let e = t.ext, lists.forbidsThirdPartyThumbnail(extension: e) { return true }
        return oracle.filenameExtensions(t.identifier).contains { lists.forbidsThirdPartyThumbnail(extension: $0) }
    }

    /// The rules in the type comment, for both points.
    static func decide(_ t: TypeFacts, point: InstalledExtension.Point, all: [Candidate], lists: AppleQuickLookLists,
                       oracle: TypeOracle) -> Prediction {
        let id = t.identifier
        let apple = all.filter { $0.ext.owner == .apple }
        let exact = all.filter { $0.ext.owner != .apple && $0.claim == id }
        let viaSupertype = all.contains { $0.ext.owner != .apple && $0.claim != id }
        let considered = sortBySpecificity(apple + exact, oracle: oracle)
        let appleExact = apple.first { $0.claim == id }
        let appleTop = sortBySpecificity(apple, oracle: oracle).first
        func result(_ w: Candidate?, _ r: Reason) -> Prediction { Prediction(point: point, winner: w, reason: r, candidates: considered) }

        if lists.isAlwaysApple(id) { return result(appleExact ?? appleTop, .appleInternal) }
        if lists.externalGeneratorsPreferred.contains(id), !exact.isEmpty {
            return pickThirdParty(exact, all: considered, point: point, reason: .externalPreferred)
        }
        if let a = appleExact { return result(a, .appleExactClaim) }
        // The built-in text generator is not an extension: it keeps .odt when QLPreviewGenerationExtension is off.
        if point == .preview, lists.textGeneratorTypes.contains(id) { return result(nil, .appleExactClaim) }
        if !exact.isEmpty { return pickThirdParty(exact, all: considered, point: point, reason: .mostSpecific) }
        if let a = appleTop { return result(a, viaSupertype ? .supertypeOnly : .mostSpecific) }
        if viaSupertype { return result(nil, .supertypeOnly) }
        return unclaimed(t, point: point, oracle: oracle)
    }

    // MARK: - Helpers

    /// Nobody claims the type: macOS handles a type it (or another app) declares itself; for
    /// dyn.*, public.data and types only Dikiz declares there is nothing but the generic card.
    static func unclaimed(_ t: TypeFacts, point: InstalledExtension.Point, oracle: TypeOracle) -> Prediction {
        let known = !t.isDynamic && !t.declaredByDikiz && !catchAllTypes.contains(t.identifier) && oracle.isDeclared(t.identifier)
        return Prediction(point: point, winner: nil, reason: known ? .builtIn : .noClaim, candidates: [])
    }

    static func candidates(for t: TypeFacts, point: InstalledExtension.Point, extensions: [InstalledExtension],
                           oracle: TypeOracle, allowDyn: Bool) -> [Candidate] {
        var out: [Candidate] = []
        let conforms = oracle.conformanceTest(for: t.identifier)
        for e in extensions where e.point == point && isConsidered(e, point: point) {
            var best: String?
            for claim in e.supportedTypes {
                let isDynClaim = claim.hasPrefix("dyn.")
                if isDynClaim && !allowDyn { continue }
                let matches: Bool
                if claim == t.identifier { matches = true }
                else if t.isDynamic || isDynClaim || catchAllTypes.contains(claim) { matches = false }
                else { matches = conforms(claim) }
                guard matches else { continue }
                if let b = best, !moreSpecific(claim, than: b, oracle: oracle) { continue }
                best = claim
            }
            if let b = best { out.append(Candidate(ext: e, claim: b)) }
        }
        return sortBySpecificity(out, oracle: oracle)
    }

    /// The thumbnail agent does not honour pluginkit elections for Apple's extensions (Hydra thumbnail,
    /// measured): an ignored Apple thumbnail extension still draws.
    static func isConsidered(_ e: InstalledExtension, point: InstalledExtension.Point) -> Bool {
        if e.isActive { return true }
        return point == .thumbnail && e.owner == .apple && e.election == .disabled
    }

    static func moreSpecific(_ a: String, than b: String, oracle: TypeOracle) -> Bool {
        a != b && oracle.conforms(a, b)
    }

    static func sortBySpecificity(_ cands: [Candidate], oracle: TypeOracle) -> [Candidate] {
        // Stable: rank = number of other claims this claim is more specific than.
        let ranked = cands.enumerated().map { (i, c) -> (Int, Int, Candidate) in
            (cands.filter { moreSpecific(c.claim, than: $0.claim, oracle: oracle) }.count, i, c)
        }
        return ranked.sorted { ($0.0, -$0.1) > ($1.0, -$1.1) }.map(\.2)
    }

    /// Other apps' exact claims: one app wins, two or more different apps are a tie (shown as ours if we are
    /// among them, flagged as a conflict).
    static func pickThirdParty(_ exact: [Candidate], all: [Candidate], point: InstalledExtension.Point, reason: Reason) -> Prediction {
        // The same bundle registered twice (two copies of an app) is not a competitor of itself.
        if Set(exact.map(\.ext.bundleID)).count > 1 {
            let dikiz = exact.first { $0.ext.owner == .dikiz }
            return Prediction(point: point, winner: dikiz ?? exact.first, reason: .tie, candidates: all)
        }
        return Prediction(point: point, winner: exact.first, reason: reason, candidates: all)
    }
}
