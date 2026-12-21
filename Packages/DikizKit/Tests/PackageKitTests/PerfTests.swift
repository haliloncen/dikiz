import AppKit
import Core
import RenderKit
import XCTest
@testable import PackageKit

/// Medians of 7 warm runs against the product budgets (thumbnail 2 s, preview first content 5 s).
/// The limits here are tighter so a regression shows up long before a user notices.
final class PerfTests: PackageTestCase {
    private func median(_ runs: Int = 7, _ body: () throws -> Void) rethrows -> Double {
        try body()                                   // warm up caches and lazy frameworks
        var t: [Double] = []
        for _ in 0..<runs { let s = DispatchTime.now().uptimeNanoseconds; try body(); t.append(Double(DispatchTime.now().uptimeNanoseconds - s) / 1e6) }
        return t.sorted()[runs / 2]
    }

    @MainActor
    func testPreviewMedians() throws {
        let box = try Sandbox()
        let urls = Samples.files.map { (fixture($0.path), $0.golden) } + (try Samples.bundles.map { (try box.bundle($0.path), $0.golden) })
        for (url, name) in urls {
            let parse = try median { _ = try PackageInspector.inspect(url: url) }
            let i = try PackageInspector.inspect(url: url)
            let render = median { _ = Offscreen.png(of: ReportView(i), size: CGSize(width: 800, height: 600)) }
            print(String(format: "perf preview %@: parse %.1f ms, render %.1f ms", name, parse, render))
            XCTAssertLessThan(parse + render, 1000, name)
        }
    }

    func testThumbnailMedians() throws {
        let box = try Sandbox()
        let urls = Samples.files.map { (fixture($0.path), $0.golden) } + (try Samples.bundles.map { (try box.bundle($0.path), $0.golden) })
        for (url, name) in urls where ViewTests.thumbnails.contains(name) {
            let ms = try median {
                let d = try XCTUnwrap(try PackageThumbnails.drawing(for: .init(url: url, maximumSize: CGSize(width: 256, height: 256), scale: 2, contentType: nil)))
                _ = ThumbnailCanvas.png(of: d, scale: 2)
            }
            print(String(format: "perf thumbnail %@: %.1f ms", name, ms))
            XCTAssertLessThan(ms, 500, name)
        }
    }

    /// A project with 20 000 file references and 200 targets (about 4 MB of pbxproj).
    func testLargeXcodeProject() throws {
        let box = try Sandbox()
        var s = "// !$*UTF8*$!\n{ archiveVersion = 1; objectVersion = 77; rootObject = P; objects = {\n"
        for i in 0..<20_000 { s += "F\(i) = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = \"Sources/Module\(i % 97)/File\(i).swift\"; sourceTree = \"<group>\"; };\n" }
        for i in 0..<200 { s += "T\(i) = {isa = PBXNativeTarget; name = Target\(i); productType = \"com.apple.product-type.framework\"; };\n" }
        s += "P = {isa = PBXProject; compatibilityVersion = \"Xcode 16.0\"; targets = (\((0..<200).map { "T\($0)" }.joined(separator: ", "))); };\n}; }\n"
        let url = try box.file("Big.xcodeproj/project.pbxproj", Data(s.utf8)).deletingLastPathComponent()
        let ms = try median(5) { _ = try PackageInspector.inspect(url: url) }
        print(String(format: "perf large pbxproj (%d KB): %.1f ms", s.utf8.count / 1024, ms))
        XCTAssertLessThan(ms, 2000)
    }

    /// Developer aid: DIKIZ_PERF=<path[:path…]> measures local files (read-only).
    func testExternalFiles() throws {
        guard let paths = ProcessInfo.processInfo.environment["DIKIZ_PERF"] else { throw XCTSkip("DIKIZ_PERF not set") }
        for p in paths.split(separator: ":") {
            let url = URL(fileURLWithPath: String(p))
            let cold = DispatchTime.now().uptimeNanoseconds
            let i = try PackageInspector.inspect(url: url)
            let first = Double(DispatchTime.now().uptimeNanoseconds - cold) / 1e6
            let ms = try median(5) { _ = try PackageInspector.inspect(url: url) }
            print(String(format: "perf external %@: first %.0f ms, median %.0f ms, icon %d", url.lastPathComponent, first, ms, i.icon == nil ? 0 : 1))
        }
    }
}
