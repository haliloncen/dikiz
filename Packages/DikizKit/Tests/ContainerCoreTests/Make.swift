import Compression
import Foundation

/// Archives built in the tests (no tools, nothing but synthetic bytes), also damaged and crafted ones.
enum Make {
    static func le(_ v: UInt64, _ bytes: Int) -> Data { Data((0..<bytes).map { UInt8(truncatingIfNeeded: v >> (8 * UInt64($0))) }) }
    static func be(_ v: UInt64, _ bytes: Int) -> Data { Data(le(v, bytes).reversed()) }

    private static let crcTable: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
    static func crc32(_ d: Data) -> UInt32 {
        crcTable.withUnsafeBufferPointer { t in
            d.withUnsafeBytes { b in ~b.reduce(UInt32.max) { t[Int(UInt8(truncatingIfNeeded: $0) ^ $1)] ^ ($0 >> 8) } }
        }
    }

    /// One gzip member (optionally with an original name).
    static func gzip(_ d: Data, name: String? = nil) throws -> Data {
        let deflated = d.isEmpty ? Data([3, 0]) : try (d as NSData).compressed(using: .zlib) as Data
        var out = Data([0x1F, 0x8B, 8, name == nil ? 0 : 8, 0, 0, 0, 0, 0, 3])
        if let name { out += Data(name.utf8) + [0] }
        return out + deflated + le(UInt64(crc32(d)), 4) + le(UInt64(d.count), 4)
    }

    /// An LZ4 frame the way the `lz4` tool writes it by default: independent 4 MB blocks, no checksums.
    static func lz4(_ d: Data) -> Data {
        var out = Data([0x04, 0x22, 0x4D, 0x18, 0x60, 0x70, 0x73])
        var p = 0
        while p < d.count {
            let block = d.subdata(in: p..<min(p + 4 << 20, d.count))
            var packed = Data(count: block.count + block.count / 255 + 64)
            let n = packed.withUnsafeMutableBytes { dst in
                block.withUnsafeBytes { src in
                    compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, dst.count,
                                              src.bindMemory(to: UInt8.self).baseAddress!, src.count, nil, COMPRESSION_LZ4_RAW)
                }
            }
            // The encoder gives up on tiny blocks: those are stored, as the tool does.
            out += n == 0 ? le(UInt64(block.count) | 1 << 31, 4) + block : le(UInt64(n), 4) + packed.prefix(n)
            p += block.count
        }
        return out + le(0, 4)
    }

    /// 512-byte tar header. `fields` overwrites byte ranges before the checksum is computed.
    static func tarHeader(_ name: String, size: UInt64 = 0, type: Character = "0", mode: Int = 0o644, link: String = "",
                          fields: [(Int, Data)] = []) -> Data {
        var h = Data(count: 512)
        func put(_ at: Int, _ d: Data) { h.replaceSubrange(at..<(at + d.count), with: d) }
        put(0, Data(name.utf8.prefix(100)))
        put(100, Data(String(format: "%07o", mode).utf8))
        put(124, Data(String(format: "%011llo", size).utf8))
        put(136, Data(String(format: "%011o", 1_700_000_000).utf8))
        put(156, Data([type.asciiValue!]))
        put(157, Data(link.utf8.prefix(100)))
        put(257, Data("ustar\u{0}00".utf8))
        for (at, d) in fields { put(at, d) }
        put(148, Data(repeating: 0x20, count: 8))
        put(148, Data(String(format: "%06o", h.reduce(0) { $0 + Int($1) }).utf8) + [0])
        return h
    }

    static func padded(_ d: Data) -> Data { d + Data(count: (512 - d.count % 512) % 512) }

    static func tar(_ files: [(String, Data)]) -> Data {
        files.reduce(into: Data()) { $0 += tarHeader($1.0, size: UInt64($1.1.count)) + padded($1.1) } + Data(count: 1024)
    }

    /// pax extended header for the next entry.
    static func pax(_ records: [(String, String)]) -> Data {
        var body = Data()
        for (k, v) in records {
            let rest = " \(k)=\(v)\n"
            var n = rest.utf8.count + 1
            while "\(n)".utf8.count + rest.utf8.count != n { n += 1 }
            body += Data("\(n)\(rest)".utf8)
        }
        return tarHeader("PaxHeaders/x", size: UInt64(body.count), type: "x") + padded(body)
    }

    struct ZipFile {
        var name: String
        var data = Data("a".utf8)
        var mode = 0o100644
        /// Sizes after the data (data descriptor), as ditto and other streaming writers do.
        var streamed = false
    }

    /// Stored zip.
    static func zip(_ files: [ZipFile]) -> Data {
        var body = Data(), cd = Data()
        for f in files {
            let name = Data(f.name.utf8), off = body.count
            let start = le(20, 2) + le(f.streamed ? 0x808 : 0x800, 2) + le(0, 2) + le(0, 2) + le(0x576E, 2)
            let sums = le(UInt64(crc32(f.data)), 4) + le(UInt64(f.data.count), 4) + le(UInt64(f.data.count), 4)
            let lengths = le(UInt64(name.count), 2) + le(0, 2)
            body += Data([0x50, 0x4B, 3, 4]) + start + (f.streamed ? Data(count: 12) : sums) + lengths + name + f.data
            if f.streamed { body += Data([0x50, 0x4B, 7, 8]) + sums }
            cd += Data([0x50, 0x4B, 1, 2]) + le(0x0314, 2) + start + sums + lengths + Data(count: 6) + le(UInt64(f.mode) << 16, 4) + le(UInt64(off), 4) + name
        }
        let count = le(UInt64(files.count), 2)
        return body + cd + Data([0x50, 0x4B, 5, 6]) + Data(count: 4) + count + count + le(UInt64(cd.count), 4) + le(UInt64(body.count), 4) + Data(count: 2)
    }

    static func zip(names: [String]) -> Data { zip(names.map { ZipFile(name: $0) }) }

    /// RPM with an empty signature header and the given main header tags.
    static func rpm(_ tags: [(tag: UInt32, type: UInt32, offset: UInt32, count: UInt32)], store: Data) -> Data {
        let magic = Data([0x8E, 0xAD, 0xE8, 0x01, 0, 0, 0, 0])
        var d = Data([0xED, 0xAB, 0xEE, 0xDB, 3, 0, 0, 0, 0, 1]) + Data("x".utf8) + Data(count: 85)
        d += magic + Data(count: 8)
        d += magic + be(UInt64(tags.count), 4) + be(UInt64(store.count), 4)
        for t in tags { for v in [t.tag, t.type, t.offset, t.count] { d += be(UInt64(v), 4) } }
        return d + store
    }

    static func ar(_ members: [(String, Data)]) -> Data {
        members.reduce(into: Data("!<arch>\n".utf8)) { out, m in
            let pad = { (s: String, n: Int) in s.padding(toLength: n, withPad: " ", startingAt: 0) }
            out += Data((pad(m.0, 16) + pad("1700000000", 12) + pad("0", 6) + pad("0", 6) + pad("100644", 8) + pad("\(m.1.count)", 10) + "`\n").utf8)
            out += m.1 + (m.1.count % 2 == 1 ? Data([0x0A]) : Data())
        }
    }

    static func xar(toc: Data) throws -> Data {
        let z = Data([0x78, 0x9C]) + (try (toc as NSData).compressed(using: .zlib) as Data) + Data(count: 4)
        return Data("xar!".utf8) + be(28, 2) + be(1, 2) + be(UInt64(z.count), 8) + be(UInt64(toc.count), 8) + be(0, 4) + z
    }

    static func repeated(_ d: Data, total: Int) -> Data {
        var out = Data(capacity: total + d.count)
        while out.count < total { out += out.isEmpty || out.count > 4 << 20 || out.count * 2 > total ? d : out }
        return out
    }
}
