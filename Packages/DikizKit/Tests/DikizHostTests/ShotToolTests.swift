import AppKit
import XCTest

/// The site and review shots (`dikiz-host-tool shot`) draw the settings window as the user sees it: the sidebar's lens
/// and General's prominent button in the accent (the system's default blue in pictures), at 2x, in English and Turkish.
/// The test runs the built tool, because the picture depends on the process.
final class ShotToolTests: XCTestCase {
    func testGeneralShotShowsTheAccentAt2x() throws {
        let tool = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("dikiz-host-tool")
        guard FileManager.default.isExecutableFile(atPath: tool.path) else {
            return XCTFail("\(tool.path) is missing: DikizHostTests depends on dikiz-host-tool, so swift test builds it")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-shot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let blue = NSColor(srgbRed: 0, green: 0x7A / 255.0, blue: 1, alpha: 1)
        for (dark, lang) in [(false, "en"), (true, "en"), (true, "tr")] {
            let out = dir.appendingPathComponent("general-\(dark)-\(lang).png")
            let run = Process()
            run.executableURL = tool
            run.arguments = ["shot", "general", out.path, "--size", "820x600", "--lang", lang] + (dark ? ["--dark"] : [])
            run.standardOutput = FileHandle.nullDevice
            try run.run()
            run.waitUntilExit()
            XCTAssertEqual(run.terminationStatus, 0)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: out)))
            XCTAssertEqual(rep.pixelsWide, 1640, "\(dark) \(lang)")
            XCTAssertEqual(rep.pixelsHigh, 1200, "\(dark) \(lang)")
            // The lens on the chosen row (in the 214 pt sidebar) and the prominent button (in the pane).
            func accentSamples(in xs: Range<Int>, saturation: CGFloat) -> Int {
                var hits = 0
                for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
                    for x in stride(from: xs.lowerBound, to: xs.upperBound, by: 2) {
                        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                        let dh = abs(c.hueComponent - blue.hueComponent)
                        if min(dh, 1 - dh) < 0.04, c.saturationComponent > saturation, c.brightnessComponent > 0.5 { hits += 1 }
                    }
                }
                return hits
            }
            // The lens is the accent laid thinly (20 % light, 30 % dark) over a 30 pt row across the sidebar's list; at 2x
            // and every second pixel that is thousands of samples. The prominent button is filled with it.
            XCTAssertGreaterThan(accentSamples(in: 0 ..< 428, saturation: 0.12), 2000, "dark=\(dark) \(lang): no accent lens in the sidebar")
            XCTAssertGreaterThan(accentSamples(in: 428 ..< 1640, saturation: 0.5), 400, "dark=\(dark) \(lang): no accent button in the pane")
        }
    }
}
