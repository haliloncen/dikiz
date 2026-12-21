import Compression
import Foundation
import PackageKitC

/// Bounded decompression with the system Compression framework (no third-party code).
enum Decompress {
    /// Raw DEFLATE stream, at most `maxOutput` bytes (extra output is cut off, not an error).
    static func rawDeflate(_ input: Data, maxOutput: Int) throws -> Data {
        try stream(input, algorithm: COMPRESSION_ZLIB, maxOutput: maxOutput)
    }

    /// zlib-wrapped DEFLATE (2-byte header, Adler-32 trailer), as used by xar and UDIF.
    static func zlib(_ input: Data, maxOutput: Int) throws -> Data {
        guard input.count >= 2 else { throw ParseError.truncated }
        let cmf = input[input.startIndex], flg = input[input.startIndex + 1]
        guard cmf & 0x0F == 8, (UInt16(cmf) << 8 | UInt16(flg)) % 31 == 0 else {
            // Some writers emit raw deflate under a "zlib" label.
            return try rawDeflate(input, maxOutput: maxOutput)
        }
        let skip = flg & 0x20 != 0 ? 6 : 2
        guard input.count > skip else { throw ParseError.truncated }
        return try rawDeflate(input.subdata(in: (input.startIndex + skip)..<input.endIndex), maxOutput: maxOutput)
    }

    /// gzip member (RFC 1952).
    static func gzip(_ input: Data, maxOutput: Int) throws -> Data {
        let r = ByteReader(input)
        guard r.hasPrefix([0x1F, 0x8B]), try r.u8(2) == 8 else { throw ParseError.invalid("not gzip") }
        let flags = try r.u8(3)
        var p = 10
        if flags & 0x04 != 0 { p += 2 + Int(try r.u16le(p)) }
        if flags & 0x08 != 0 { while try r.u8(p) != 0 { p += 1 }; p += 1 }
        if flags & 0x10 != 0 { while try r.u8(p) != 0 { p += 1 }; p += 1 }
        if flags & 0x02 != 0 { p += 2 }
        try r.check(p, 0)
        return try rawDeflate(input.subdata(in: (input.startIndex + p)..<input.endIndex), maxOutput: maxOutput)
    }

    /// xz/LZMA2 container.
    static func xz(_ input: Data, maxOutput: Int) throws -> Data {
        try stream(input, algorithm: COMPRESSION_LZMA, maxOutput: maxOutput)
    }

    static func lzfse(_ input: Data, maxOutput: Int) throws -> Data {
        try stream(input, algorithm: COMPRESSION_LZFSE, maxOutput: maxOutput)
    }

    /// bzip2 (system libbz2), one or more concatenated streams.
    static func bzip2(_ input: Data, maxOutput: Int) throws -> Data {
        guard ByteReader(input).hasPrefix(Array("BZh".utf8)) else { throw ParseError.invalid("not bzip2") }
        let chunk = 256 * 1024
        var output = Data()
        var buffer = [CChar](repeating: 0, count: chunk)
        let deadline = Deadline(seconds: Caps.parseSeconds)
        return try input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Data in
            guard let base = raw.bindMemory(to: CChar.self).baseAddress else { return output }
            var consumed = 0
            while consumed < raw.count, output.count < maxOutput {
                var s = bz_stream()
                guard BZ2_bzDecompressInit(&s, 0, 0) == BZ_OK else { throw ParseError.invalid("decoder init") }
                defer { BZ2_bzDecompressEnd(&s) }
                s.next_in = UnsafeMutablePointer(mutating: base + consumed)       // libbz2 never writes to its input
                s.avail_in = UInt32(clamping: raw.count - consumed)
                var rc = BZ_OK
                while rc == BZ_OK, output.count < maxOutput {
                    let before = s.avail_in
                    let produced = buffer.withUnsafeMutableBufferPointer { dst -> Int in
                        s.next_out = dst.baseAddress
                        s.avail_out = UInt32(chunk)
                        rc = BZ2_bzDecompress(&s)
                        return chunk - Int(s.avail_out)
                    }
                    buffer.withUnsafeBytes { output.append(contentsOf: $0.prefix(min(produced, maxOutput - output.count))) }
                    if produced == 0, s.avail_in == before, rc == BZ_OK { return output }        // truncated stream
                    if deadline.expired { throw ParseError.tooLarge("decompression time") }
                }
                guard rc == BZ_OK || rc == BZ_STREAM_END else {
                    if output.isEmpty { throw ParseError.invalid("corrupt compressed data") }
                    return output                                                                // damaged or trailing bytes
                }
                consumed = raw.count - Int(s.avail_in)
                if s.avail_in == 0 { break }
            }
            return output
        }
    }

    /// Detects gzip / zlib / bzip2 / xz by magic and decodes; otherwise returns the input.
    static func auto(_ input: Data, maxOutput: Int) throws -> Data {
        let r = ByteReader(input)
        if r.hasPrefix([0x1F, 0x8B]) { return try gzip(input, maxOutput: maxOutput) }
        if r.hasPrefix([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) { return try xz(input, maxOutput: maxOutput) }
        if r.hasPrefix(Array("BZh".utf8)) { return try bzip2(input, maxOutput: maxOutput) }
        if r.hasPrefix([0x78]), input.count > 2, (UInt16(input[input.startIndex]) << 8 | UInt16(input[input.startIndex + 1])) % 31 == 0 {
            return try zlib(input, maxOutput: maxOutput)
        }
        return input.count > maxOutput ? input.prefix(maxOutput) : input
    }

    private static func stream(_ input: Data, algorithm: compression_algorithm, maxOutput: Int) throws -> Data {
        if input.isEmpty { return Data() }
        let chunk = 64 * 1024
        var output = Data()
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { dst.deallocate() }
        var s = compression_stream(dst_ptr: dst, dst_size: chunk, src_ptr: UnsafePointer(dst), src_size: 0, state: nil)
        guard compression_stream_init(&s, COMPRESSION_STREAM_DECODE, algorithm) == COMPRESSION_STATUS_OK else {
            throw ParseError.invalid("decoder init")
        }
        defer { compression_stream_destroy(&s) }
        let deadline = Deadline(seconds: Caps.parseSeconds)
        try input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            s.src_ptr = base
            s.src_size = input.count
            while true {
                s.dst_ptr = dst
                s.dst_size = chunk
                let status = compression_stream_process(&s, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunk - s.dst_size
                if produced > 0 {
                    let room = maxOutput - output.count
                    output.append(dst, count: min(produced, max(0, room)))
                    if output.count >= maxOutput { return }
                }
                switch status {
                case COMPRESSION_STATUS_END: return
                case COMPRESSION_STATUS_OK:
                    if produced == 0 && s.src_size == 0 { return }   // input exhausted (truncated stream)
                    if deadline.expired { throw ParseError.tooLarge("decompression time") }
                default:
                    if output.isEmpty { throw ParseError.invalid("corrupt compressed data") }
                    return
                }
            }
        }
        return output
    }
}
