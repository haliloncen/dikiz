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

    // Pictures. The size in the header is checked before anything is decoded (`RenderKit.SourcePicture`).
    /// Source pixels of a picture that is decoded as a whole.
    public static let pictureMaxPixels = 64 * 1024 * 1024
    /// Working memory of one decoder: that many pixels at 8 bytes, what ImageIO needs at most for ordinary 8-bit
    /// files. Formats that need less per pixel may be larger, 16-bit and float ones must be smaller.
    public static let pictureMaxBytes = pictureMaxPixels * 8
    /// Formats ImageIO reduces while it reads them (JPEG, HEIC, plain PNG ...): memory does not grow with the picture.
    public static let streamedPictureMaxPixels = 1024 * 1024 * 1024
    /// PNG is unpacked from its first to its last row, about 1.3 s for this many pixels.
    public static let pngMaxPixels = 400_000_000
    /// A picture in a PDF page that Core Graphics unpacks as a whole (4 bytes per pixel).
    public static let pdfPictureMaxPixels = 150_000_000
    /// All pictures of one diagram as they are kept for drawing.
    public static let diagramPictureBytes = 512 * 1024 * 1024
    /// All pictures of one web page, decoded. WebKit only decodes the visible ones.
    public static let pagePictureBytes = 1024 * 1024 * 1024

    // Memory (phys_footprint) targets.
    public static let typicalMemoryMB = 150
    public static let worstCaseMemoryMB = 600
    /// RunningBoard soft limit for Quick Look extensions on this Mac (jetsam plist).
    public static let systemSoftLimitMB = 1324
}
