import AppKit
import Core
import RenderKit
import SwiftUI

@MainActor
public final class DiagnosticsModel: ObservableObject {
    @Published public var query = ""
    @Published public var assumeInstalled = true
    @Published public private(set) var inventory: ExtensionInventory?
    @Published public private(set) var report: DiagnosticsReport?
    @Published public private(set) var isWorking = false
    @Published public private(set) var queries: [String] = TypeFacts.catalogQueries()

    /// Settings the next report must use; those the current (or running) report was built with.
    private var wanted = SharedSettings()
    private var reported: SharedSettings?
    private var activeScans = 0
    private var generation = 0
    private let scanner: @Sendable () -> ExtensionInventory
    private let oracle: TypeOracle

    /// `scanner` lists the installed extensions; the default asks pluginkit (read-only). The shot tool passes
    /// one that reads only the system's ExtensionKit folder, so pictures do not depend on this Mac. `oracle` answers the
    /// type questions; the default asks this Mac's type database (LaunchServices), tests pass a fixed one.
    public init(scanner: @escaping @Sendable () -> ExtensionInventory = { ExtensionInventory.scanSystem() }, oracle: TypeOracle = .system) {
        self.scanner = scanner
        self.oracle = oracle
    }

    public var registeredDikiz: [InstalledExtension] {
        inventory?.extensions.filter { $0.owner == .dikiz && !$0.isVirtual } ?? []
    }

    public func scan(settings: SharedSettings) async {
        wanted = settings
        activeScans += 1
        isWorking = true
        let scanner = self.scanner
        let inv = await Task.detached(priority: .userInitiated) { scanner() }.value
        activeScans -= 1
        inventory = inv
        if registeredDikiz.isEmpty == false { assumeInstalled = false }
        await rebuild()
    }

    public func check(settings: SharedSettings) async {
        let parts = query.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" || $0 == ";" }).map(String.init)
        queries = parts.isEmpty ? TypeFacts.catalogQueries() : parts
        if inventory == nil { await scan(settings: settings) } else { await rebuild(settings: settings) }
    }

    public func showAllCatalog(settings: SharedSettings) async {
        query = ""
        await check(settings: settings)
    }

    /// First scan, or a new report if the settings differ from those of the current one. The pane
    /// calls this whenever it appears, because families are switched while it is off screen.
    @discardableResult
    public func refresh(settings: SharedSettings) -> Task<Void, Never>? {
        wanted = settings
        if inventory == nil { return activeScans > 0 ? nil : Task { await scan(settings: settings) } }
        return reported == settings ? nil : Task { await rebuild() }
    }

    public func rebuild(settings: SharedSettings) async {
        wanted = settings
        await rebuild()
    }

    /// Builds the report for the current queries. A newer call wins over older, slower ones.
    private func rebuild() async {
        guard let inv = inventory else { return }
        generation += 1
        let gen = generation
        let qs = queries, assume = assumeInstalled, settings = wanted
        reported = settings
        isWorking = true
        let imports = ImportedType.ofMainBundle
        let virtuals = ExtensionInventory.virtualDikiz()
        let oracle = self.oracle
        let built = await Task.detached(priority: .userInitiated) {
            DiagnosticsReport.make(queries: qs, inventory: inv, oracle: oracle.memoized(), imports: imports,
                                   settings: settings, assumeInstalled: assume, virtualDikiz: virtuals)
        }.value
        guard gen == generation else { return }
        report = built
        isWorking = activeScans > 0
    }
}
