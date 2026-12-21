import Compression
import ContainerCore
import Core
import Foundation

/// Reads one zip entry through a small window. A 3MF model part or a sliced plate can be hundreds of
/// megabytes of text; inflating it as a whole would use up the memory budget before parsing starts.
/// The archive itself stays memory-mapped (clean pages do not count as footprint).
struct ZipEntryStream {
    enum Outcome: Equatable { case complete, stopped, damaged }

    static var windowSize = 4 << 20 // variable for tests: tiny windows cut every item in two

    private let body: Data
    private let method: UInt16
    private let expected: Int

    /// Same checks as `ZipArchive.data`: encryption, method, bounds and absurd compression ratios.
    init(url: URL, entry: ZipArchive.Entry, maxBytes: Int) throws {
        guard !entry.isEncrypted else { throw Print3DError.unsupported("encrypted zip entry") }
        guard entry.method == 0 || entry.method == 8 else { throw Print3DError.unsupported("zip method \(entry.method)") }
        guard entry.uncompressedSize <= UInt64(maxBytes) else { throw Print3DError.tooLarge("\(entry.uncompressedSize) bytes") }
        if entry.compressedSize > 0, entry.uncompressedSize / entry.compressedSize > 1000, entry.uncompressedSize > 16 << 20 {
            throw Print3DError.corrupt("zip ratio")
        }
        let file = try FileReading.mappedForParsing(url, maxBytes: .max)
        let start: Int = try file.withReader { r in
            guard let at = Int(exactly: entry.localHeaderOffset), at <= r.count, r.u32le(at) == 0x0403_4b50,
                  let name = r.u16le(at + 26), let extra = r.u16le(at + 28) else { throw Print3DError.corrupt("zip local header") }
            return at + 30 + Int(name) + Int(extra)
        }
        guard start <= file.count, entry.compressedSize <= UInt64(file.count - start) else { throw Print3DError.truncated("zip entry") }
        body = file[(file.startIndex + start)..<(file.startIndex + start + Int(entry.compressedSize))]
        method = entry.method
        expected = Int(entry.uncompressedSize)
    }

    /// Calls `consume(window, isLast)` with consecutive pieces. It returns how many bytes it used; the
    /// rest comes again at the start of the next window. nil stops reading.
    func forEachWindow(_ consume: (UnsafeRawBufferPointer, Bool) throws -> Int?) throws -> Outcome {
        if method == 0 { return try body.withUnsafeBytes { try consume($0, true) } == nil ? .stopped : .complete }
        guard expected > 0, !body.isEmpty else { return expected == 0 ? .complete : .damaged }
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { throw Print3DError.corrupt("inflate init") }
        defer { compression_stream_destroy(stream) }
        var capacity = min(Self.windowSize, expected + 1)
        var window = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        defer { window.deallocate() }
        var filled = 0, produced = 0
        return try body.withUnsafeBytes { raw in
            guard let source = raw.bindMemory(to: UInt8.self).baseAddress else { return .damaged }
            stream.pointee.src_ptr = source
            stream.pointee.src_size = raw.count
            while true {
                stream.pointee.dst_ptr = window + filled
                stream.pointee.dst_size = capacity - filled
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let got = capacity - filled - stream.pointee.dst_size
                filled += got
                produced += got
                let failed = status != COMPRESSION_STATUS_OK && status != COMPRESSION_STATUS_END
                let ended = status == COMPRESSION_STATUS_END || failed || got == 0 || produced > expected
                if !ended && filled < capacity { continue } // the decoder may return early
                guard let used = try consume(UnsafeRawBufferPointer(start: window, count: filled), ended) else { return .stopped }
                if ended { return status == COMPRESSION_STATUS_END && produced == expected ? .complete : .damaged }
                let rest = filled - min(max(used, 0), filled)
                if rest == capacity { // one item is longer than the window
                    guard capacity < 64 << 20 else { throw Print3DError.corrupt("item without an end") }
                    let larger = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity * 2)
                    larger.update(from: window, count: rest)
                    window.deallocate()
                    window = larger
                    capacity *= 2
                } else if rest > 0 {
                    memmove(window, window + filled - rest, rest)
                }
                filled = rest
            }
        }
    }
}
