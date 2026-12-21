import Compression
import Foundation

/// Raw DEFLATE and gzip decoding with an output cap (zip-bomb safe), on Apple's Compression.
public enum Inflate {
    public enum InflateError: Error, Equatable {
        case notGzip, corrupt, tooLarge
    }

    /// Decodes raw DEFLATE (RFC 1951) data, refusing to produce more than `maxOutput` bytes.
    public static func raw(_ input: Data, maxOutput: Int) throws -> Data {
        if input.isEmpty { return Data() }
        var out = Data()
        let chunk = 64 * 1024
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { dst.deallocate() }
        let streamPtr = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPtr.deallocate() }
        guard compression_stream_init(streamPtr, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw InflateError.corrupt
        }
        defer { compression_stream_destroy(streamPtr) }
        return try input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Data in
            guard let base = src.bindMemory(to: UInt8.self).baseAddress else { return Data() }
            streamPtr.pointee.src_ptr = base
            streamPtr.pointee.src_size = input.count
            while true {
                streamPtr.pointee.dst_ptr = dst
                streamPtr.pointee.dst_size = chunk
                let status = compression_stream_process(streamPtr, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunk - streamPtr.pointee.dst_size
                if produced > 0 {
                    if out.count + produced > maxOutput { throw InflateError.tooLarge }
                    out.append(dst, count: produced)
                }
                switch status {
                case COMPRESSION_STATUS_END: return out
                case COMPRESSION_STATUS_OK:
                    // No progress and no input left: truncated stream.
                    if produced == 0 && streamPtr.pointee.src_size == 0 { throw InflateError.corrupt }
                default: throw InflateError.corrupt
                }
            }
        }
    }

    public static func isGzip(_ data: Data) -> Bool {
        data.count >= 3 && data[data.startIndex] == 0x1f && data[data.startIndex + 1] == 0x8b && data[data.startIndex + 2] == 8
    }

    /// Decodes the first member of a gzip stream (RFC 1952).
    public static func gunzip(_ data: Data, maxOutput: Int) throws -> Data {
        guard isGzip(data), data.count >= 18 else { throw InflateError.notGzip }
        let b = [UInt8](data.prefix(min(data.count, 64 * 1024)))
        let flags = b[3]
        var p = 10
        if flags & 0x04 != 0 { // FEXTRA
            guard p + 2 <= b.count else { throw InflateError.corrupt }
            p += 2 + (Int(b[p]) | Int(b[p + 1]) << 8)
        }
        if flags & 0x08 != 0 { while p < b.count && b[p] != 0 { p += 1 }; p += 1 } // FNAME
        if flags & 0x10 != 0 { while p < b.count && b[p] != 0 { p += 1 }; p += 1 } // FCOMMENT
        if flags & 0x02 != 0 { p += 2 } // FHCRC
        guard p < data.count else { throw InflateError.corrupt }
        let body = data.subdata(in: (data.startIndex + p)..<data.endIndex)
        return try raw(body, maxOutput: maxOutput)
    }
}
