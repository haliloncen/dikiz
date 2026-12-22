import Foundation

/// Time and size budgets (docs/architecture.md). Modules read these instead of hard-coding numbers.
public enum Limits {
    // Time budgets (internal ceilings; the system's own timeouts are unknown on macOS 27).
    public static let thumbnailBudget: TimeInterval = 2.0
    public static let previewFirstContentBudget: TimeInterval = 5.0

    // Text.
    public static let binarySniffBytes = 8 * 1024          // NUL in first 8 KB = binary
    public static let textFullColourBytes = 2 * 1024 * 1024 // <= 2 MB: colour everything
    public static let textVisibleColourBytes = 8 * 1024 * 1024 // 2..8 MB: colour visible region
    public static let textShownBytesWhenHuge = 2 * 1024 * 1024 // > 8 MB: show first 2 MB + band
    public static let longLineNoColour = 4_000              // longer lines are not coloured
    public static let longLineFold = 5_000                  // longer lines are folded in view
    public static let foldsBeforeFirstScreen = 64 * 1024    // shorter texts look for their blocks at once
    public static let thumbnailTextBytes = 64 * 1024        // thumbnails read at most this much
    public static let thumbnailTextLines = 80

    // Containers.
    public static let archiveMaxNesting = 2

    // Memory (phys_footprint) targets.
    public static let typicalMemoryMB = 150
    public static let worstCaseMemoryMB = 600
    /// RunningBoard soft limit for Quick Look extensions on this Mac (jetsam plist).
    public static let systemSoftLimitMB = 1324
}
