import Core
import Foundation

/// A monotonic time limit shared by all steps of one read. Size limits stop the known bombs;
/// this stops the rest: past the limit a reader returns what it has instead of running on.
public struct Deadline {
    private let end: UInt64

    public static let never = Deadline(end: .max)
    public static func after(_ seconds: Double) -> Deadline {
        Deadline(end: DispatchTime.now().uptimeNanoseconds + UInt64(max(0, min(seconds, 3600)) * 1e9))
    }
    /// Half the time budget: the other half is for decoding, layout and drawing.
    public static func preview() -> Deadline { after(Limits.previewFirstContentBudget / 2) }
    public static func thumbnail() -> Deadline { after(Limits.thumbnailBudget / 2) }

    public var expired: Bool { end != .max && DispatchTime.now().uptimeNanoseconds >= end }
}
