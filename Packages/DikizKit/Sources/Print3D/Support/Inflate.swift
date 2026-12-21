import Compression
import Foundation

/// DEFLATE helpers on Apple's Compression framework (raw DEFLATE = COMPRESSION_ZLIB).
/// Streaming so callers can stop early (Blender TEST block, bounded G-code blocks).
enum Inflate {
    /// Inflates a raw DEFLATE stream, producing at most `maxOutput` bytes.
    /// `stopAfter` lets a caller stop once it has enough output (returns what it has).
    static func raw(_ input: Data, maxOutput: Int, expected: Int? = nil, deadline: Deadline = .none) throws -> Data {
        if let expected, expected > 0, expected <= maxOutput {
            // Fast path: single call into a buffer of the expected size.
            var out = Data(count: expected)
            let written = out.withUnsafeMutableBytes { dst -> Int in
                input.withUnsafeBytes { src -> Int in
                    guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                          let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(d, expected, s, input.count, nil, COMPRESSION_ZLIB)
                }
            }
            if written == expected { return out }
        }
        return try stream(input, maxOutput: maxOutput, deadline: deadline)
    }

    /// Streaming inflate. Stops at `maxOutput` bytes (returns the prefix) or at the end of the stream.
    static func stream(_ input: Data, maxOutput: Int, deadline: Deadline = .none) throws -> Data {
        var out = Data()
        try streamChunks(input, maxOutput: maxOutput, deadline: deadline) { chunk in
            out.append(chunk)
            return true
        }
        return out
    }

    /// Calls `sink` with decompressed chunks; `sink` returns false to stop.
    static func streamChunks(_ input: Data, maxOutput: Int, deadline: Deadline = .none, sink: (Data) -> Bool) throws {
        guard !input.isEmpty else { return }
        let chunk = 256 * 1024
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { dst.deallocate() }
        let streamPtr = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPtr.deallocate() }
        guard compression_stream_init(streamPtr, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw Print3DError.corrupt("inflate init")
        }
        defer { compression_stream_destroy(streamPtr) }
        var produced = 0
        try input.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            guard let s = src.bindMemory(to: UInt8.self).baseAddress else { return }
            streamPtr.pointee.src_ptr = s
            streamPtr.pointee.src_size = input.count
            while true {
                streamPtr.pointee.dst_ptr = dst
                streamPtr.pointee.dst_size = chunk
                let status = compression_stream_process(streamPtr, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let n = chunk - streamPtr.pointee.dst_size
                if n > 0 {
                    let take = min(n, maxOutput - produced)
                    produced += take
                    if !sink(Data(bytes: dst, count: take)) { return }
                    if produced >= maxOutput { return }
                }
                switch status {
                case COMPRESSION_STATUS_END: return
                case COMPRESSION_STATUS_OK:
                    if n == 0 && streamPtr.pointee.src_size == 0 { return } // input exhausted (truncated)
                    if deadline.expired { return }
                default:
                    if produced > 0 { return } // keep what we decoded from a damaged tail
                    throw Print3DError.corrupt("inflate")
                }
            }
        }
    }

    /// zlib stream (2-byte header + DEFLATE + Adler32): strips the header when present.
    static func zlib(_ input: Data, maxOutput: Int, expected: Int? = nil) throws -> Data {
        if input.count >= 2 {
            let cmf = input[input.startIndex], flg = input[input.startIndex + 1]
            if cmf & 0x0F == 8, (UInt16(cmf) << 8 | UInt16(flg)) % 31 == 0 {
                return try raw(input.dropFirst(2), maxOutput: maxOutput, expected: expected)
            }
        }
        return try raw(input, maxOutput: maxOutput, expected: expected)
    }

    /// gzip member: parses the header and inflates the DEFLATE body.
    static func gzip(_ input: Data, maxOutput: Int, deadline: Deadline = .none) throws -> Data {
        let body = try gzipBody(input)
        return try stream(body, maxOutput: maxOutput, deadline: deadline)
    }

    /// The DEFLATE body of a gzip member (after the RFC 1952 header).
    static func gzipBody(_ input: Data) throws -> Data {
        try input.withReader { r -> Data in
            guard r.u8(0) == 0x1F, r.u8(1) == 0x8B, r.u8(2) == 8, let flags = r.u8(3) else { throw Print3DError.notRecognized("gzip") }
            var p = 10
            if flags & 4 != 0 { guard let xlen = r.u16le(p) else { throw Print3DError.truncated("gzip") }; p += 2 + Int(xlen) }
            if flags & 8 != 0 { while let c = r.u8(p), c != 0 { p += 1 }; p += 1 }
            if flags & 16 != 0 { while let c = r.u8(p), c != 0 { p += 1 }; p += 1 }
            if flags & 2 != 0 { p += 2 }
            guard p < r.count else { throw Print3DError.truncated("gzip") }
            return input[(input.startIndex + p)...] // a slice: the file stays mapped
        }
    }

    /// Raw DEFLATE encoder (tests and fixtures).
    static func deflate(_ input: Data) -> Data {
        guard !input.isEmpty else { return Data([0x03, 0x00]) }
        let cap = input.count + 1024 + input.count / 10
        var out = Data(count: cap)
        let n = out.withUnsafeMutableBytes { dst -> Int in
            input.withUnsafeBytes { src -> Int in
                compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, cap,
                                          src.bindMemory(to: UInt8.self).baseAddress!, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        return out.prefix(n)
    }
}

/// CRC-32 (IEEE) for zip/bgcode checks and test fixtures.
enum CRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }
    static func checksum(_ data: Data, seed: UInt32 = 0) -> UInt32 {
        var c = ~seed
        for b in data { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return ~c
    }
}
