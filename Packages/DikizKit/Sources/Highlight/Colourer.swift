import AppKit
import Core
import SwiftHighlight
import TextCore

/// One styled range ready to apply: UTF-16 range in the document plus an attribute set.
public struct StyledRun: @unchecked Sendable {
    public var range: NSRange
    public var attributes: [NSAttributedString.Key: Any]
}

/// Line-based colouring with resumable state. The document is tokenised line by line with
/// SwiftHighlight's `LineTokenizer`; the tokenizer state is checkpointed every
/// `checkpointStride` lines so any line range can be coloured later without re-tokenising from
/// the top (lazy colouring of the visible region for big files). Lines longer than
/// `Limits.longLineNoColour` are left uncoloured (their state still advances).
public final class Colourer: @unchecked Sendable {
    public let text: NSString
    public let index: LineIndex
    public let language: Language
    public let palette: CodePalette
    let registry: LanguageRegistry
    static let checkpointStride = 64

    private var checkpoints: [LineState]   // checkpoints[k] = state at the start of line k*stride
    private let lock = NSLock()

    public init(text: NSString, index: LineIndex? = nil, language: Language, palette: CodePalette,
                registry: LanguageRegistry = CodeLanguages.registry) {
        self.text = text
        self.index = index ?? LineIndex(text)
        self.language = language
        self.palette = palette
        self.registry = registry
        self.checkpoints = [LineState(language: language)]
    }

    public var lineCount: Int { index.count }

    /// Styled runs for `lines` (clamped). Thread-safe; tokenises from the nearest checkpoint.
    public func runs(lines: Range<Int>) -> [StyledRun] {
        let lo = max(0, min(lines.lowerBound, index.count)), hi = max(lo, min(lines.upperBound, index.count))
        guard hi > lo, language.id != "plaintext" else { return [] }
        lock.lock(); defer { lock.unlock() }
        let tokenizer = positionedTokenizer(at: lo)
        var out: [StyledRun] = []
        for line in lo..<hi {
            let r = index.contentRange(of: line, in: text)
            if r.length <= Limits.longLineNoColour * 8 {
                let s = text.substring(with: r)
                let tokens = tokenizer.tokenize(s)
                if r.length <= Limits.longLineNoColour, !tokens.isEmpty {
                    appendRuns(tokens, line: s, base: r.location, into: &out)
                }
            }
            recordCheckpoint(after: line, tokenizer)
        }
        return out
    }

    /// Number of lines whose start state is known without tokenising (for progress decisions).
    public var checkpointedLines: Int {
        lock.lock(); defer { lock.unlock() }
        return min(index.count, (checkpoints.count - 1) * Self.checkpointStride)
    }

    /// Tokenises forward to record checkpoints up to `line` (background pass for big files).
    public func prepareCheckpoints(upTo line: Int, shouldStop: () -> Bool = { false }) {
        let target = min(line, index.count)
        var next = checkpointedLines
        while next < target {
            if shouldStop() { return }
            next = min(target, next + Self.checkpointStride * 64)
            lock.lock()
            _ = positionedTokenizer(at: next)
            lock.unlock()
        }
    }

    /// Caller holds `lock`. A tokenizer whose state is the start of `line`.
    private func positionedTokenizer(at line: Int) -> LineTokenizer {
        let stride = Self.checkpointStride
        let k = min(line / stride, checkpoints.count - 1)
        let tokenizer = LineTokenizer(language: language, state: checkpoints[k], registry: registry)
        var l = k * stride
        while l < line {
            let r = index.contentRange(of: l, in: text)
            if r.length <= Limits.longLineNoColour * 8 { _ = tokenizer.tokenize(text.substring(with: r)) }
            recordCheckpoint(after: l, tokenizer)
            l += 1
        }
        return tokenizer
    }

    /// Caller holds `lock`. After tokenising `line`, the tokenizer state is the start of line+1.
    private func recordCheckpoint(after line: Int, _ tokenizer: LineTokenizer) {
        let next = line + 1
        if next % Self.checkpointStride == 0, next / Self.checkpointStride == checkpoints.count {
            checkpoints.append(tokenizer.state)
        }
    }

    private func appendRuns(_ tokens: [Token], line: String, base: Int, into out: inout [StyledRun]) {
        let utf8Count = line.utf8.count
        let ascii = utf8Count == line.utf16.count
        var map: [Int] = []
        if !ascii {
            // utf8 offset → utf16 offset
            map = [Int](repeating: 0, count: utf8Count + 1)
            var u8 = 0, u16 = 0
            for scalar in line.unicodeScalars {
                let n8 = UTF8.width(scalar), n16 = UTF16.width(scalar)
                for j in 0..<n8 { map[u8 + j] = u16 }
                u8 += n8; u16 += n16
            }
            map[utf8Count] = u16
        }
        for t in tokens {
            let a = min(t.range.lowerBound, utf8Count), b = min(t.range.upperBound, utf8Count)
            guard b > a else { continue }
            let s16 = ascii ? a : map[a], e16 = ascii ? b : map[b]
            guard e16 > s16 else { continue }
            out.append(StyledRun(range: NSRange(location: base + s16, length: e16 - s16), attributes: palette.attributes(for: t.scope)))
        }
    }

    /// Whole-document attributed string (small texts, thumbnails, the public render API).
    public func attributedString(lines: Range<Int>? = nil) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text as String, attributes: palette.baseAttributes)
        result.beginEditing()
        for run in runs(lines: lines ?? 0..<index.count) { result.addAttributes(run.attributes, range: run.range) }
        result.endEditing()
        return result
    }
}
