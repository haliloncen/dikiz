import Core
import RenderKit
import XCTest
@testable import Print3D

/// Optional local check against real files: `DIKIZ_P3D_CORPUS=<text file with one path per line>`.
/// Prints totals per extension and reasons only; never names, paths or contents, and keeps nothing.
final class CorpusTests: XCTestCase {
    func testLocalCorpus() throws {
        guard let list = ProcessInfo.processInfo.environment["DIKIZ_P3D_CORPUS"] else { throw XCTSkip("no DIKIZ_P3D_CORPUS") }
        struct Stat { var n = 0, preview = 0, thumb = 0, partial = 0; var slowPreview = 0.0, slowThumb = 0.0; var why: [String: Int] = [:] }
        var stats: [String: Stat] = [:]
        func ms(_ t: UInt64) -> Double { Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6 }
        for path in try String(contentsOfFile: list, encoding: .utf8).split(separator: "\n") {
            autoreleasepool {
                let url = URL(fileURLWithPath: String(path)), ext = url.pathExtension.lowercased()
                var s = stats[ext] ?? Stat()
                s.n += 1
                var t = DispatchTime.now().uptimeNanoseconds
                do {
                    guard let kind = Print3DKind.detect(url: url) else { throw Print3DError.notRecognized("kind") }
                    let c = try Print3DPreview.load(kind: kind, url: url, deadline: Deadline(seconds: Limits.previewFirstContentBudget * 0.6))
                    switch c {
                    case .message: s.why["message card", default: 0] += 1
                    case .text: s.why["shown as text", default: 0] += 1
                    case .image(_, let image, _, let sections, let notes):
                        s.preview += 1
                        if image == nil { s.why["no embedded image", default: 0] += 1 }
                        if sections.isEmpty { s.why["no sections", default: 0] += 1 }
                        if !notes.isEmpty { s.partial += 1 }
                    case .model(let m, let g):
                        s.preview += 1
                        if m.isEmpty && g == nil { s.why["no geometry", default: 0] += 1 }
                        if m.partial { s.partial += 1 }
                    case .gcode(let g):
                        s.preview += 1
                        if g.toolpath?.hasExtrusion != true { s.why["no toolpath", default: 0] += 1 }
                        if g.toolpath?.partial == true { s.partial += 1 }
                    case .vector(let d):
                        s.preview += 1
                        if d.isEmpty { s.why["empty drawing", default: 0] += 1 }
                        if d.partial { s.partial += 1 }
                    }
                } catch let e as Print3DError {
                    s.why["preview: " + String(describing: e).prefix(60), default: 0] += 1
                } catch { s.why["preview: \(type(of: error))", default: 0] += 1 }
                s.slowPreview = max(s.slowPreview, ms(t))
                t = DispatchTime.now().uptimeNanoseconds
                let d = try? Print3DThumbnails.drawing(for: ThumbnailInput(url: url, maximumSize: CGSize(width: 256, height: 256), scale: 2, contentType: nil))
                if let d, ThumbnailCanvas.png(of: d, scale: 1) != nil { s.thumb += 1 }
                s.slowThumb = max(s.slowThumb, ms(t))
                stats[ext] = s
            }
        }
        for (ext, s) in stats.sorted(by: { $0.key < $1.key }) {
            print("corpus .\(ext): n=\(s.n) preview=\(s.preview) thumb=\(s.thumb) notes/partial=\(s.partial) slowest preview=\(Int(s.slowPreview)) ms thumb=\(Int(s.slowThumb)) ms \(s.why.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key)=\($0.value)" }.joined(separator: "; "))")
        }
    }
}
