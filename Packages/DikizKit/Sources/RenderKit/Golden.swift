import AppKit
import Foundation

/// Golden-output helpers for tests (text/HTML and PNG with a tolerance).
/// Set DIKIZ_UPDATE_GOLDEN=1 to (re)write the golden file instead of comparing.
public enum Golden {
    public static var updating: Bool { ProcessInfo.processInfo.environment["DIKIZ_UPDATE_GOLDEN"] == "1" }

    /// Returns nil when `actual` matches the golden text file (or it was just written), else a diff summary.
    public static func checkText(_ actual: String, golden url: URL) -> String? {
        if updating || !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? actual.write(to: url, atomically: true, encoding: .utf8)
            return updating ? nil : "golden \(url.lastPathComponent) did not exist; written now, re-run"
        }
        let expected = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        if expected == actual { return nil }
        let a = actual.split(separator: "\n", omittingEmptySubsequences: false)
        let e = expected.split(separator: "\n", omittingEmptySubsequences: false)
        for i in 0..<max(a.count, e.count) where (i < a.count ? a[i] : "") != (i < e.count ? e[i] : "") {
            return "line \(i + 1): expected «\(i < e.count ? e[i] : "")» got «\(i < a.count ? a[i] : "")»"
        }
        return "differs"
    }

    /// Mean absolute per-channel difference (0...1) between two PNGs of the same size; nil if sizes differ.
    public static func imageDifference(_ a: Data, _ b: Data) -> Double? {
        guard let ra = NSBitmapImageRep(data: a), let rb = NSBitmapImageRep(data: b),
              ra.pixelsWide == rb.pixelsWide, ra.pixelsHigh == rb.pixelsHigh else { return nil }
        var total = 0.0
        var n = 0
        let step = max(1, (ra.pixelsWide * ra.pixelsHigh) / 40_000)
        var i = 0
        while i < ra.pixelsWide * ra.pixelsHigh {
            let x = i % ra.pixelsWide, y = i / ra.pixelsWide
            if let ca = ra.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), let cb = rb.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                total += abs(ca.redComponent - cb.redComponent) + abs(ca.greenComponent - cb.greenComponent) + abs(ca.blueComponent - cb.blueComponent)
                n += 3
            }
            i += step
        }
        return n == 0 ? 0 : total / Double(n)
    }

    /// PNG golden check with tolerance (default 2% mean difference).
    public static func checkImage(_ png: Data, golden url: URL, tolerance: Double = 0.02) -> String? {
        if updating || !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? png.write(to: url)
            return updating ? nil : "golden \(url.lastPathComponent) did not exist; written now, re-run"
        }
        guard let expected = try? Data(contentsOf: url) else { return "cannot read golden" }
        guard let diff = imageDifference(png, expected) else { return "image size differs from golden" }
        return diff <= tolerance ? nil : String(format: "image differs: %.4f > %.4f", diff, tolerance)
    }
}
