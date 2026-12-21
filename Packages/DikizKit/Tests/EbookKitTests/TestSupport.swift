import ContainerCore
import Foundation
import XCTest

/// Deterministic random numbers (SplitMix64) so a failing fuzz case can be replayed.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func below(_ n: Int) -> Int { n <= 0 ? 0 : Int(next() % UInt64(n)) }
}

/// Minimal zip writer (stored entries) for building adversarial and large containers in tests.
enum TestZip {
    private static let crcTable: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { raw in for b in raw { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) } }
        return c ^ 0xFFFF_FFFF
    }

    static func archive(_ entries: [(String, Data)]) -> Data {
        var out = Data(), central = Data()
        func le16(_ v: Int, _ d: inout Data) { d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF)) }
        func le32(_ v: UInt32, _ d: inout Data) { for s in [0, 8, 16, 24] { d.append(UInt8((v >> UInt32(s)) & 0xFF)) } }
        for (name, data) in entries {
            let offset = UInt32(out.count), crc = crc32(data), size = UInt32(data.count), n = Data(name.utf8)
            le32(0x0403_4B50, &out); le16(20, &out); le16(0x0800, &out); le16(0, &out); le16(0, &out); le16(0x5D93, &out)
            le32(crc, &out); le32(size, &out); le32(size, &out); le16(n.count, &out); le16(0, &out)
            out.append(n); out.append(data)
            le32(0x0201_4B50, &central); le16(20, &central); le16(20, &central); le16(0x0800, &central); le16(0, &central)
            le16(0, &central); le16(0x5D93, &central); le32(crc, &central); le32(size, &central); le32(size, &central)
            le16(n.count, &central); le16(0, &central); le16(0, &central); le16(0, &central); le16(0, &central)
            le32(0, &central); le32(offset, &central); central.append(n)
        }
        let start = UInt32(out.count)
        out.append(central)
        le32(0x0605_4B50, &out); le16(0, &out); le16(0, &out); le16(entries.count, &out); le16(entries.count, &out)
        le32(UInt32(central.count), &out); le32(start, &out); le16(0, &out)
        return out
    }

    /// Decompressed entries of a fixture, or nil when it is not a zip.
    static func entries(of url: URL) -> [(String, Data)]? {
        guard let zip = try? ZipArchive(url: url) else { return nil }
        return zip.entries.filter { !$0.name.hasSuffix("/") }.compactMap { e in
            (try? zip.data(for: e, maxBytes: 8 << 20)).map { (e.name, $0) }
        }
    }
}

/// One-colour greyscale PNG (1 bit per pixel): huge sizes stay a few KB.
func solidPNG(_ w: Int, _ h: Int) throws -> Data {
    func be(_ v: UInt32) -> Data { Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: v >> UInt32($0)) }) }
    func chunk(_ type: String, _ d: Data) -> Data { be(UInt32(d.count)) + Data(type.utf8) + d + be(TestZip.crc32(Data(type.utf8) + d)) }
    let raw = Data(count: h * ((w + 7) / 8 + 1))
    let adler = UInt32(raw.count % 65521) << 16 | 1 // all bytes are zero
    let z = Data([0x78, 0x9C]) + (try (raw as NSData).compressed(using: .zlib) as Data) + be(adler)
    return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + chunk("IHDR", be(UInt32(w)) + be(UInt32(h)) + Data([1, 0, 0, 0, 0])) + chunk("IDAT", z) + chunk("IEND", Data())
}

enum Mutator {
    /// Bit flips, truncation, huge length fields, duplicated and removed ranges.
    static func mutate(_ data: Data, _ rng: inout SeededRandom) -> Data {
        var b = [UInt8](data)
        guard !b.isEmpty else { return data }
        switch rng.below(6) {
        case 0: for _ in 0..<(1 + rng.below(8)) { b[rng.below(b.count)] ^= UInt8(1 << rng.below(8)) }
        case 1: b.removeLast(rng.below(b.count))
        case 2:
            let p = rng.below(b.count)
            for k in p..<min(b.count, p + 4) { b[k] = 0xFF }
        case 3:
            let p = rng.below(b.count), n = min(b.count - p, 1 + rng.below(64))
            b.insert(contentsOf: Array(b[p..<(p + n)]), at: rng.below(b.count))
        case 4:
            let p = rng.below(b.count)
            b.removeSubrange(p..<min(b.count, p + 1 + rng.below(64)))
        default: for _ in 0..<(1 + rng.below(16)) { b[rng.below(b.count)] = UInt8(rng.below(256)) }
        }
        return Data(b)
    }

    static let extremes = ["99999999999999999999999", "-9223372036854775808", "9223372036854775807", "1e300", "-1e300", "nan", "inf", "-1", "0", "4294967296", "1e-300"]

    /// Replaces one to four numbers with values that overflow or trap when converted carelessly:
    /// digit runs in text, 8-byte reals and integers in binary property lists.
    static func extremeNumbers(_ data: Data, _ rng: inout SeededRandom) -> Data {
        var b = [UInt8](data)
        if b.starts(with: Array("bplist".utf8)) {
            let spots = b.indices.filter { (b[$0] == 0x23 || b[$0] == 0x13) && $0 + 8 < b.count }
            for _ in 0..<(1 + rng.below(4)) where !spots.isEmpty {
                let at = spots[rng.below(spots.count)]
                let bits = [1e300, -1e300, .nan, .infinity, -.infinity, 1e10][rng.below(6)].bitPattern
                for k in 0..<8 { b[at + 1 + k] = UInt8(truncatingIfNeeded: bits >> UInt64(56 - 8 * k)) }
            }
            return Data(b)
        }
        for _ in 0..<(1 + rng.below(4)) {
            var runs: [Range<Int>] = []
            var start: Int?
            for i in 0...b.count {
                let digit = i < b.count && b[i] >= 0x30 && b[i] <= 0x39
                if digit, start == nil { start = i }
                if !digit, let s = start { runs.append(s..<i); start = nil }
            }
            guard !runs.isEmpty else { return data }
            b.replaceSubrange(runs[rng.below(runs.count)], with: Array(extremes[rng.below(extremes.count)].utf8))
        }
        return Data(b)
    }
}

final class TempFolder {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    func file(_ name: String, _ data: Data) throws -> URL {
        let u = url.appendingPathComponent(name)
        try data.write(to: u)
        return u
    }
}

/// Runs `body` on ≥ `rounds` variants of a fixture: half mutate the raw file, half (for zips)
/// mutate one decompressed entry and store it again, so the inner parsers are reached too. Then
/// `numberRounds` variants put extreme numbers into one entry (or the raw file).
/// Returns the number of cases and the slowest one in seconds.
func fuzzFixture(_ url: URL, rounds: Int = 240, numberRounds: Int = 160, seed: UInt64 = 1, _ body: (URL) -> Void) throws -> (cases: Int, slowest: Double) {
    let folder = try TempFolder()
    let original = try Data(contentsOf: url)
    let inner = TestZip.entries(of: url)
    var rng = SeededRandom(seed)
    var slowest = 0.0
    let pictures = ["png", "jpg", "jpeg"]
    let numbered = (inner ?? []).indices.filter { !pictures.contains((inner![$0].0 as NSString).pathExtension.lowercased()) }
    for i in 0..<(rounds + numberRounds) {
        autoreleasepool {
            var variant: Data
            if i >= rounds {
                if var entries = inner, !numbered.isEmpty {
                    let k = numbered[rng.below(numbered.count)]
                    entries[k].1 = Mutator.extremeNumbers(entries[k].1, &rng)
                    variant = TestZip.archive(entries)
                } else {
                    variant = Mutator.extremeNumbers(original, &rng)
                }
            } else if i % 2 == 1, var entries = inner, !entries.isEmpty {
                let k = rng.below(entries.count)
                entries[k].1 = Mutator.mutate(entries[k].1, &rng)
                variant = TestZip.archive(entries)
            } else {
                variant = Mutator.mutate(original, &rng)
            }
            guard let file = try? folder.file("case-\(i)." + url.pathExtension, variant) else { return }
            let t = DispatchTime.now().uptimeNanoseconds
            body(file)
            slowest = max(slowest, Double(DispatchTime.now().uptimeNanoseconds - t) / 1e9)
            try? FileManager.default.removeItem(at: file)
        }
    }
    return (rounds + numberRounds, slowest)
}

/// Median of `runs` warm runs in milliseconds (one unmeasured run first).
func medianMS(runs: Int = 7, _ body: () throws -> Void) rethrows -> Double {
    try autoreleasepool { try body() }
    var t: [Double] = []
    for _ in 0..<runs {
        let s = DispatchTime.now().uptimeNanoseconds
        try autoreleasepool { try body() }
        t.append(Double(DispatchTime.now().uptimeNanoseconds - s) / 1e6)
    }
    return t.sorted()[runs / 2]
}

/// Physical footprint of this process in bytes.
func footprint() -> Int {
    var i = task_vm_info_data_t()
    var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &i) { p in
        p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) }
    }
    return Int(i.phys_footprint)
}

/// Runs `body` once; returns its time and the largest footprint growth seen while it ran
/// (sampled every 2 ms, because the kernel's own peak covers the whole test process).
func bounded(_ label: String, _ body: () throws -> Void) rethrows -> (seconds: Double, megabytes: Double) {
    let before = footprint()
    final class Sampler: @unchecked Sendable {
        let lock = NSLock(), done = DispatchSemaphore(value: 0)
        var peak = 0, running = true
        /// Records the current footprint; false when the measurement is over.
        func sample() -> Bool { lock.withLock { peak = max(peak, footprint()); return running } }
        func stop() { lock.withLock { running = false }; done.wait() }
    }
    let sampler = Sampler()
    Thread.detachNewThread {
        while sampler.sample() { usleep(2000) }
        sampler.done.signal()
    }
    defer { sampler.stop() }
    let t = DispatchTime.now().uptimeNanoseconds
    try autoreleasepool { try body() }
    let seconds = Double(DispatchTime.now().uptimeNanoseconds - t) / 1e9
    _ = sampler.sample()
    let grown = Double(sampler.peak - before) / 1e6
    print(String(format: "BOUND %@: %.0f ms, footprint +%.0f MB", label, seconds * 1000, grown))
    return (seconds, grown)
}
