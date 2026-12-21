import Foundation
import SwiftHighlight
@testable import Highlight

/// Formats the tokens of consecutive lines as `scope«text»` (golden dumps).
final class LineTokenizerProbe {
    private let tokenizer: LineTokenizer

    init(language: Language) {
        tokenizer = LineTokenizer(language: language, state: LineState(language: language), registry: CodeLanguages.registry)
    }

    func describe(_ line: String) -> String {
        let tokens = tokenizer.tokenize(line)
        let bytes = Array(line.utf8)
        return tokens.compactMap { t -> String? in
            guard t.range.upperBound <= bytes.count, !t.range.isEmpty else { return nil }
            let s = String(decoding: bytes[t.range], as: UTF8.self)
            if s.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
            return "\(t.scope)«\(s)»"
        }.joined(separator: " ")
    }
}
