import XCTest
import RenderKit
@testable import PackageKit

/// Every fixture's full text report, compared with Fixtures/golden/<name>.txt.
final class GoldenTests: PackageTestCase {
    func testFiles() throws {
        for (path, name) in Samples.files {
            let url = fixture(path)
            do {
                let text = try PackageInspector.inspect(url: url).report.plainText
                if let diff = Golden.checkText(text, golden: golden("\(name).txt")) { XCTFail("\(path): \(diff)") }
            } catch { XCTFail("\(path): \(error)") }
        }
    }

    func testBundles() throws {
        let box = try Sandbox()
        for (path, name) in Samples.bundles {
            do {
                let url = try box.bundle(path)
                let text = try PackageInspector.inspect(url: url).report.plainText
                if let diff = Golden.checkText(text, golden: golden("\(name).txt")) { XCTFail("\(path): \(diff)") }
            } catch { XCTFail("\(path): \(error)") }
        }
    }

    /// Developer aid: DIKIZ_DUMP=<path[:path…]> prints the report of any local file.
    func testDumpExternalFile() throws {
        guard let paths = ProcessInfo.processInfo.environment["DIKIZ_DUMP"] else { throw XCTSkip("DIKIZ_DUMP not set") }
        for p in paths.split(separator: ":") {
            let url = URL(fileURLWithPath: String(p))
            let t = Date()
            let result = Result { try PackageInspector.inspect(url: url) }
            let ms = Date().timeIntervalSince(t) * 1000
            switch result {
            case .success(let i): print("### \(String(format: "%.0f", ms)) ms icon=\(i.icon != nil) hero=\(i.hero != nil)\n\(i.report.plainText)")
            case .failure(let e): print("### FAILED \(url.lastPathComponent): \(e)")
            }
        }
    }
}
