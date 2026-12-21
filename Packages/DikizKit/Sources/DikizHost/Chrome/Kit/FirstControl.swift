// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Window/WideGeneralSection.swift (VerticalAlignment.firstControl). Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: only the alignment is ported.
import SwiftUI

extension VerticalAlignment {
    private enum FirstControl: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[.top] }
    }

    /// The line of a column's first control, for columns that stand side by side: a column whose first control has a
    /// caption above it stands on the control's line, not on the caption's.
    static let firstControl = VerticalAlignment(FirstControl.self)
}
