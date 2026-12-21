import AppKit
import COpenEXR
import Core
import Foundation
import RenderKit
import XCTest
@testable import MediaKit

/// Golden files live next to the sources (Fixtures/golden) so DIKIZ_UPDATE_GOLDEN=1 rewrites them in place.
func golden(_ name: String, file: String = #filePath) -> URL {
    URL(fileURLWithPath: file).deletingLastPathComponent().appendingPathComponent("Fixtures/golden").appendingPathComponent(name)
}

/// All binary/text fixtures with the kind they must be detected as.
let mediaFixtures: [(String, MediaKind)] = [
    ("subs/sample.srt", .subtitles), ("subs/sample.vtt", .subtitles), ("subs/sample.ass", .subtitles),
    ("subs/sample.ssa", .subtitles), ("subs/sample.sbv", .subtitles), ("subs/cp1254.srt", .subtitles),
    ("images/sample.qoi", .qoi), ("images/sample8.pcx", .pcx), ("images/sample24.pcx", .pcx), ("images/mono.pcx", .pcx),
    ("images/sample.xbm", .xbm), ("images/sample.xpm", .xpm), ("images/sample.wbmp", .wbmp), ("images/sample.apng", .apng),
    ("images/sample.psb", .psb),
    ("eps/dos_tiff.eps", .eps), ("eps/epsi.epsi", .eps), ("eps/photoshop.eps", .eps), ("eps/plain.ps", .eps),
    ("fonts/sample.woff", .woff), ("fonts/sample.woff2", .woff2),
    ("audio/sample.flac", .xiphAudio), ("audio/nocover.flac", .xiphAudio), ("audio/sample.ogg", .xiphAudio), ("audio/sample.opus", .xiphAudio),
    ("midi/sample.mid", .midi), ("midi/sample.rmi", .midi),
    ("matroska/sample.webm", .matroska), ("matroska/sample.mka", .matroska),
]

extension XCTestCase {
    func tempFile(_ data: Data, ext: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mediakit-\(UUID().uuidString).\(ext)")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func previewInput(_ url: URL) -> PreviewInput {
        PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: "media", settings: SharedSettings())
    }

    func thumbnailInput(_ url: URL, side: CGFloat = 256, scale: CGFloat = 1) -> ThumbnailInput {
        ThumbnailInput(url: url, maximumSize: CGSize(width: side, height: side), scale: scale, contentType: nil)
    }

    /// Renders a drawing to a PNG the way the appex does.
    func png(_ d: ThumbnailDrawing, scale: CGFloat = 1) -> Data? { ThumbnailCanvas.png(of: d, scale: scale) }

    /// EXR fixture written with the COpenEXR test writer. `pixel(part, channel, x, y)`.
    func exrFile(width: Int, height: Int, compression: exr_compression_t, half: Bool = true, parts: [String]? = nil,
                 channels: [String], tile: Int = 0, pixel: (Int, String, Int, Int) -> Float) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mediakit-\(UUID().uuidString).exr")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let nparts = parts?.count ?? 1
        var planes: [Float] = []
        planes.reserveCapacity(nparts * channels.count * width * height)
        for p in 0..<nparts { for c in channels { for y in 0..<height { for x in 0..<width { planes.append(pixel(p, c, x, y)) } } } }
        let names = channels.map { strdup($0)! }
        let partNames = parts?.map { strdup($0)! }
        defer { names.forEach { free($0) }; partNames?.forEach { free($0) } }
        var cNames: [UnsafePointer<CChar>?] = names.map { UnsafePointer($0) }
        var cParts: [UnsafePointer<CChar>?] = partNames?.map { UnsafePointer($0) } ?? []
        let rv = url.path.withCString { path in
            cNames.withUnsafeMutableBufferPointer { n in
                cParts.withUnsafeMutableBufferPointer { pn in
                    dikiz_exr_write(path, Int32(width), Int32(height), compression, half ? EXR_PIXEL_HALF : EXR_PIXEL_FLOAT,
                                             Int32(nparts), pn.isEmpty ? nil : pn.baseAddress, Int32(channels.count), n.baseAddress, planes, Int32(tile))
                }
            }
        }
        XCTAssertEqual(rv, exrOK)
        return url
    }
}

/// Fixtures that are text (line ends matter).
let textFixtures = ["subs/sample.srt", "subs/sample.vtt", "subs/sample.ass", "subs/sample.ssa", "subs/sample.sbv",
                    "images/sample.xbm", "images/sample.xpm", "eps/epsi.epsi", "eps/photoshop.eps", "eps/plain.ps"]

enum LineEnd: String, CaseIterable {
    case lf = "\n", crlf = "\r\n", cr = "\r"
    /// The same text (LF in the fixture) with this line end.
    func applied(to data: Data) -> Data {
        var out = Data()
        for b in data { if b == 0x0A { out.append(contentsOf: rawValue.utf8) } else { out.append(b) } }
        return out
    }
}

/// Deterministic mutations for robustness tests.
struct SplitMix64 {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func below(_ n: Int) -> Int { n <= 0 ? 0 : Int(next() % UInt64(n)) }
}

/// Numbers written over the numbers of a text file.
let extremeNumbers = ["0", "-1", "65535", "65536", "2147483648", "4294967295", "9223372036854775807", "9223372036854775808",
                      "18446744073709551615", "9999999999999", "1e308", "nan", "-9223372036854775808"]

/// Bytes written over binary fields: integers at their limits, and floats no Int can hold.
let extremeFields: [[UInt8]] = {
    func be<T: FixedWidthInteger>(_ v: T) -> [UInt8] { withUnsafeBytes(of: v.bigEndian) { Array($0) } }
    let wide: [UInt64] = [.max, UInt64(Int64.max), 1 << 63, Double.infinity.bitPattern, Double.nan.bitPattern, Double(1e300).bitPattern]
    let narrow: [UInt32] = [.max, UInt32(Int32.max), 1 << 31, Float.infinity.bitPattern, Float.nan.bitPattern, Float(1e30).bitPattern]
    return wide.map(be) + narrow.map(be) + narrow.map { be($0).reversed() } + [be(UInt16.max), be(UInt16(0x8000)), [0x80, 0], [0, 0x80]]
}()

func mutate(_ data: Data, _ rng: inout SplitMix64) -> Data {
    var b = [UInt8](data)
    switch rng.below(6) {
    case 4: // an extreme value in one field
        let field = extremeFields[rng.below(extremeFields.count)]
        guard b.count > field.count else { return data }
        let p = rng.below(b.count - field.count)
        b.replaceSubrange(p..<(p + field.count), with: field)
    case 5: // an extreme number instead of one run of digits (text formats)
        var runs: [Range<Int>] = []
        var i = 0
        while i < b.count && runs.count < 4000 {
            let start = i
            while i < b.count && (0x30...0x39).contains(b[i]) { i += 1 }
            if i > start { runs.append(start..<i) } else { i += 1 }
        }
        guard !runs.isEmpty else { return data }
        // Headers matter most: half of the time one of the first runs.
        let run = rng.below(2) == 0 ? runs[rng.below(min(12, runs.count))] : runs[rng.below(runs.count)]
        b.replaceSubrange(run, with: Array(extremeNumbers[rng.below(extremeNumbers.count)].utf8))
    case 0: // truncate
        b = Array(b.prefix(rng.below(b.count + 1)))
    case 1: // random bytes
        for _ in 0..<(1 + rng.below(16)) where !b.isEmpty { b[rng.below(b.count)] = UInt8(truncatingIfNeeded: rng.next()) }
    case 2: // extreme values (sizes, counts)
        for _ in 0..<(1 + rng.below(4)) where !b.isEmpty {
            let p = rng.below(b.count), v: UInt8 = [0x00, 0x7F, 0x80, 0xFF][rng.below(4)]
            for i in p..<min(b.count, p + 1 + rng.below(8)) { b[i] = v }
        }
    default: // drop or duplicate a slice
        guard b.count > 4 else { return Data(b) }
        let a = rng.below(b.count - 2), n = 1 + rng.below(min(64, b.count - a - 1))
        if rng.below(2) == 0 { b.removeSubrange(a..<(a + n)) } else { b.insert(contentsOf: b[a..<(a + n)], at: rng.below(b.count)) }
    }
    return Data(b)
}
