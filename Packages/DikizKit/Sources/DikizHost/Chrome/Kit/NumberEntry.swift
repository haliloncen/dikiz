// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Model/NumberEntry.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: Readout.plain only, in L10n.locale.
import Foundation

/// The little editor behind a clicked value: digits and one decimal mark, nothing else. Comma and point both work; the
/// text shows the language's own mark.
public struct NumberEntry: Equatable, Sendable {
    public private(set) var text = ""
    public var decimals: Int
    /// The decimal mark the text is written with: "," in Turkish, "." in English.
    public var mark: Character
    /// The old value is still shown and the first digit replaces it.
    public private(set) var isFresh: Bool

    public init(_ text: String, decimals: Int, mark: Character = ",") {
        self.text = text
        self.decimals = decimals
        self.mark = mark
        isFresh = true
    }

    public mutating func type(_ characters: String) {
        for character in characters {
            if isFresh, character.isASCII, character.isNumber || ",.".contains(character) {
                text = ""
                isFresh = false
            }
            if character.isASCII, character.isNumber {
                if let at = text.firstIndex(of: mark), text.distance(from: at, to: text.endIndex) > decimals { continue }
                if text.count < 6 { text.append(character) }
            } else if ",.".contains(character), decimals > 0, !text.contains(mark) {
                text += text.isEmpty ? "0\(mark)" : String(mark)
            }
        }
    }

    public mutating func deleteBackward() {
        if isFresh {
            text = ""
            isFresh = false
        } else if !text.isEmpty {
            text.removeLast()
        }
    }

    public var value: Double? { Double(text.replacingOccurrences(of: String(mark), with: ".")) }
}

/// Numbers as the window shows them, in the language it is shown in: "1.5" or "1,5". Through Foundation's formatters and
/// `L10n.locale`, never by hand.
public enum Readout {
    public static func plain(_ value: Double, decimals: Int = 0) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)).grouping(.never).locale(L10n.locale))
    }

    /// What `plain` writes between the whole number and its decimals.
    static var decimalMark: Character { L10n.locale.decimalSeparator?.first ?? "." }
}
