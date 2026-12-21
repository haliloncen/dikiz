// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/PanelKit/NumberRow.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: comment for Dikiz (⌘1–5).
/// The digit keys by their place on the keyboard, not by what they type. On Turkish Q some of the number row needs ⌥, and
/// on AZERTY the row types & é " ' ( … without ⇧, so ⌘1 … ⌘5 (the settings window's sections) go by key
/// code.
public enum NumberRow {
    /// The key codes of 1 … 9, in that order.
    public static let keyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    /// 1 … 9 for a key of the number row, nil for any other key.
    public static func digit(keyCode: UInt16) -> Int? { keyCodes.firstIndex(of: keyCode).map { $0 + 1 } }
}
