// swift-tools-version: 6.2
//
// DikizKit: every module the Quick Look extensions share.
//
// Layout: the blocks below are grouped by file family (the extension that uses them). Adding a
// dependency = one line in the family's `externalPackages` block plus one line in the
// module's `deps` array.
//
// Language mode: Swift 6 tools, Swift 5 language mode for our targets (no strict
// concurrency checking). External packages keep their own language mode.
import PackageDescription

// MARK: - External packages (pinned exactly)
let externalPackages: [Package.Dependency] = [
    // shared
    .package(url: "https://github.com/CreatureSurvive/SwiftHighlight.git", exact: "1.0.0"), // MIT
    .package(url: "https://github.com/swiftlang/swift-cmark.git", exact: "0.9.0"),        // BSD-2 (cmark-gfm)
    .package(url: "https://github.com/jpsim/Yams.git", exact: "6.4.1"),                  // MIT

    // code

    // markdown

    // plain

    // print3d
    .package(url: "https://github.com/facebook/zstd.git", exact: "1.6.0"),               // BSD-3-Clause (dual BSD/GPLv2; used under BSD)

    // data

    // archive (zstd: declared once, in the print3d block)

    // package

    // media

    // design-ebook

    // diagram-folder
    .package(url: "https://github.com/airbnb/lottie-ios.git", exact: "4.6.1"),           // Apache-2.0

    // app

]

// MARK: - Per-module dependencies
let swiftHighlight: Target.Dependency = .product(name: "SwiftHighlight", package: "SwiftHighlight")
let cmarkGFM: Target.Dependency = .product(name: "cmark-gfm", package: "swift-cmark")
let cmarkGFMExtensions: Target.Dependency = .product(name: "cmark-gfm-extensions", package: "swift-cmark")
let yams: Target.Dependency = .product(name: "Yams", package: "Yams")

// shared
let coreDeps: [Target.Dependency] = []
let typeCatalogDeps: [Target.Dependency] = ["Core"]
let renderKitDeps: [Target.Dependency] = ["Core"]
// code
let textCoreDeps: [Target.Dependency] = ["Core"]
let highlightDeps: [Target.Dependency] = ["Core", "TextCore", "RenderKit", "SecretSniff", swiftHighlight]
// plain
let secretSniffDeps: [Target.Dependency] = ["Core", "TextCore"]
let plainKitDeps: [Target.Dependency] = ["Core", "TextCore", "SecretSniff", "Highlight", "RenderKit", "TypeCatalog"]
// markdown
let markdownCoreDeps: [Target.Dependency] = ["Core", "TextCore", "Highlight", "RenderKit", "SecretSniff", cmarkGFM, cmarkGFMExtensions, yams]
// archive
let containerCoreDeps: [Target.Dependency] = ["Core", "RenderKit", "TextCore", "SecretSniff", "ContainerCoreC", .product(name: "libzstd", package: "zstd")]
// print3d
let print3DDeps: [Target.Dependency] = ["Core", "RenderKit", "ContainerCore", "SecretSniff", .product(name: "libzstd", package: "zstd")]
// data
let dataKitDeps: [Target.Dependency] = ["Core", "TextCore", "RenderKit", "SecretSniff", "TypeCatalog"]
// package
let packageKitDeps: [Target.Dependency] = ["Core", "RenderKit", "ContainerCore", "SecretSniff", "PackageKitC"]
// media
let mediaKitDeps: [Target.Dependency] = ["Core", "RenderKit", "ContainerCore", "TextCore", "SecretSniff", "COpenEXR"]
// design-ebook
let designKitDeps: [Target.Dependency] = ["Core", "RenderKit", "ContainerCore", "SecretSniff"]
let ebookKitDeps: [Target.Dependency] = ["Core", "RenderKit", "ContainerCore", "SecretSniff", "DesignKit"]
// diagram-folder
let diagramKitDeps: [Target.Dependency] = ["Core", "TextCore", "RenderKit", "SecretSniff", "ContainerCore", .product(name: "Lottie", package: "lottie-ios")]
let folderKitDeps: [Target.Dependency] = ["Core", "RenderKit"]

// MARK: - Extra targets of a family (C shims, helpers) and of the host app
let extraTargets_code: [Target] = []
let extraTargets_markdown: [Target] = []
let extraTargets_plain: [Target] = []
let extraTargets_print3d: [Target] = []
let extraTargets_data: [Target] = []
let extraTargets_archive: [Target] = [
    // C shim: vendored BSD-2 libarchive headers (system /usr/lib/libarchive.2.dylib) + system bzlib/zlib.
    .target(name: "ContainerCoreC", path: "Sources/ContainerCoreC",
            linkerSettings: [.linkedLibrary("archive"), .linkedLibrary("bz2"), .linkedLibrary("z")]),
]
let extraTargets_package: [Target] = [
    .target(name: "PackageKitC", path: "Sources/PackageKitC", linkerSettings: [.linkedLibrary("bz2")]),   // system libbz2
]
let extraTargets_media: [Target] = [
    // OpenEXRCore 3.3.17 (BSD-3-Clause), vendored C; see Sources/COpenEXR/README.md.
    .target(name: "COpenEXR", path: "Sources/COpenEXR", exclude: ["README.md", "LICENSE.md"],
            sources: ["src"], publicHeadersPath: "include",
            cSettings: [.headerSearchPath("src")], linkerSettings: [.linkedLibrary("z")]),
]
let extraTargets_designEbook: [Target] = []
let extraTargets_diagramFolder: [Target] = []
let extraTargets_app: [Target] = [
    // Host app logic and SwiftUI panes. The app target compiles these same files directly
    // (App/target.yml sources); SwiftPM builds them here only for tests and the host tool.
    .target(name: "DikizHost", dependencies: [
        "Core", "TypeCatalog", "RenderKit", "TextCore", "SecretSniff", "PlainKit", "Highlight",
        "MarkdownCore", "ContainerCore", "Print3D", "DataKit", "PackageKit", "MediaKit",
        "DesignKit", "EbookKit", "DiagramKit", "FolderKit",
    ], path: "Sources/DikizHost"),
    // dikiz-host-tool: ShotToolTests runs the built tool (its shots must show the active look).
    .testTarget(name: "DikizHostTests", dependencies: ["DikizHost", "Core", "RenderKit", "TypeCatalog", "dikiz-host-tool"],
                path: "Tests/DikizHostTests", resources: [.copy("Fixtures")]),
    // swift run dikiz-host-tool notices|icon|diagnose (regenerates the notices file and app icon).
    .executableTarget(name: "dikiz-host-tool", dependencies: ["DikizHost", "RenderKit"], path: "Sources/dikiz-host-tool",
                      exclude: ["ThirdParty"]),
]

// MARK: - Module table
let swift5: [SwiftSetting] = []

/// (module name, dependencies). Every module gets a library product of the same name,
/// a test target "<Module>Tests" and a Fixtures folder.
let modules: [(String, [Target.Dependency])] = [
    ("Core", coreDeps),
    ("TypeCatalog", typeCatalogDeps),
    ("RenderKit", renderKitDeps),
    ("TextCore", textCoreDeps),
    ("SecretSniff", secretSniffDeps),
    ("PlainKit", plainKitDeps),
    ("Highlight", highlightDeps),
    ("MarkdownCore", markdownCoreDeps),
    ("ContainerCore", containerCoreDeps),
    ("Print3D", print3DDeps),
    ("DataKit", dataKitDeps),
    ("PackageKit", packageKitDeps),
    ("MediaKit", mediaKitDeps),
    ("DesignKit", designKitDeps),
    ("EbookKit", ebookKitDeps),
    ("DiagramKit", diagramKitDeps),
    ("FolderKit", folderKitDeps),
]

var targets: [Target] = []
for (name, deps) in modules {
    // Every module may ship files in Sources/<Module>/Resources (JS/CSS/grammars/fonts...):
    // read them with Bundle.module.url(forResource: "Resources/<file>", withExtension: nil).
    targets.append(.target(name: name, dependencies: deps, resources: [.copy("Resources")], swiftSettings: swift5))
    targets.append(.testTarget(
        name: "\(name)Tests",
        dependencies: [.target(name: name), "Core"],
        resources: [.copy("Fixtures")],
        swiftSettings: swift5
    ))
}

// Tools: catalog generator and the end-to-end thumbnail CLI.
targets += [
    .target(name: "CatalogTool", dependencies: ["TypeCatalog", "Core", yams], swiftSettings: swift5),
    .executableTarget(name: "gen-catalog", dependencies: ["CatalogTool"], swiftSettings: swift5),
    .executableTarget(name: "qlthumbs", dependencies: ["Core"], swiftSettings: swift5),
    .executableTarget(name: "qlpreviews", dependencies: ["Core"], swiftSettings: swift5),
    .executableTarget(name: "dikiz-render", dependencies: ["DikizHost", "Core", "RenderKit", "TypeCatalog"], swiftSettings: swift5),
    // Appex shells (base classes for every extension).
    .target(name: "AppexSupport", dependencies: ["Core", "RenderKit", "TypeCatalog"], swiftSettings: swift5),
    .testTarget(name: "AppexSupportTests", dependencies: ["AppexSupport", "Core", "RenderKit"], swiftSettings: swift5),
    .testTarget(name: "CatalogToolTests", dependencies: ["CatalogTool", "TypeCatalog"],
                resources: [.copy("Fixtures")], swiftSettings: swift5),
]
targets += extraTargets_code + extraTargets_markdown + extraTargets_plain + extraTargets_print3d
targets += extraTargets_data + extraTargets_archive + extraTargets_package + extraTargets_media
targets += extraTargets_designEbook + extraTargets_diagramFolder + extraTargets_app

let package = Package(
    name: "DikizKit",
    platforms: [.macOS(.v26)],
    products: modules.map { .library(name: $0.0, targets: [$0.0]) } + [
        .library(name: "AppexSupport", targets: ["AppexSupport"]),
        .executable(name: "gen-catalog", targets: ["gen-catalog"]),
        .executable(name: "qlthumbs", targets: ["qlthumbs"]),
        .executable(name: "qlpreviews", targets: ["qlpreviews"]),
        .executable(name: "dikiz-render", targets: ["dikiz-render"]),
    ],
    dependencies: externalPackages,
    targets: targets,
    swiftLanguageModes: [.v5]
)
