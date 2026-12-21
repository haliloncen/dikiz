import Foundation
import libzstd

/// zstd streams (RFC 8878) through facebook/zstd, with an output cap and a deadline.
enum Zstd {
    /// Decodes concatenated frames. `complete` is false when the cap or the deadline stopped it, or
    /// when the data ends early; what was decoded until then is still returned.
    static func decode(_ input: Data, maxOutput: Int, deadline: Deadline = .none) throws -> (Data, complete: Bool) {
        guard let ctx = ZSTD_createDCtx() else { throw Print3DError.corrupt("zstd context") }
        defer { ZSTD_freeDCtx(ctx) }
        // Blender uses small windows; refuse frames that ask for more than 128 MB.
        ZSTD_DCtx_setParameter(ctx, ZSTD_d_windowLogMax, 27)
        var out = Data()
        var chunk = [UInt8](repeating: 0, count: ZSTD_DStreamOutSize())
        var failed = false, complete = false
        input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var src = ZSTD_inBuffer(src: raw.baseAddress, size: raw.count, pos: 0)
            var pending = 0 // 0 = at a frame boundary
            while true {
                if out.count >= maxOutput || deadline.expired { return }
                let before = src.pos
                let produced: Int = chunk.withUnsafeMutableBytes { buf in
                    var dst = ZSTD_outBuffer(dst: buf.baseAddress, size: buf.count, pos: 0)
                    pending = ZSTD_decompressStream(ctx, &dst, &src)
                    return ZSTD_isError(pending) == 0 ? dst.pos : -1
                }
                if produced < 0 { failed = true; return }
                out.append(contentsOf: chunk[0..<min(produced, maxOutput - out.count)])
                // 0 means the frame is fully decoded and flushed.
                if src.pos >= src.size && pending == 0 { complete = true; return }
                if src.pos >= src.size && produced < chunk.count { return }
                if src.pos == before && produced == 0 { return }
            }
        }
        if failed && out.isEmpty { throw Print3DError.corrupt("zstd") }
        return (out, complete && !failed)
    }

    /// Encoder for synthetic test files.
    static func encode(_ input: Data) -> Data {
        var out = Data(count: ZSTD_compressBound(input.count))
        let n = out.withUnsafeMutableBytes { dst in input.withUnsafeBytes { src in ZSTD_compress(dst.baseAddress, dst.count, src.baseAddress, src.count, 3) } }
        return ZSTD_isError(n) == 0 ? out.prefix(n) : Data()
    }
}
