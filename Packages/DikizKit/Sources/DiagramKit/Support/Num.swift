import CoreGraphics
import Foundation

/// The only way numbers from a file become `Int`, sizes or coordinates. `Int(_: Double)` traps
/// on NaN, infinity and anything outside 64 bits, and CoreGraphics misbehaves on huge values,
/// so every file-derived number is clamped to a range that still draws sensibly.
enum Num {
    /// Coordinates and lengths in scene units. Larger than any real drawing.
    static let maxCoordinate: Double = 1e7
    static let fontSizes: ClosedRange<CGFloat> = 1...1000
    static let lineWidths: ClosedRange<CGFloat> = 0...1000

    /// `v` rounded towards zero and limited to `range`; NaN becomes `fallback`.
    static func int(_ v: Double, in range: ClosedRange<Int>, or fallback: Int = 0) -> Int {
        if v.isNaN { return min(max(fallback, range.lowerBound), range.upperBound) }
        if v <= Double(range.lowerBound) { return range.lowerBound }
        if v >= Double(range.upperBound) { return range.upperBound }
        return Int(v)
    }

    static func int(_ v: CGFloat, in range: ClosedRange<Int>, or fallback: Int = 0) -> Int { int(Double(v), in: range, or: fallback) }

    /// Whole number for display ("500 × 400"), never negative.
    static func display(_ v: Double) -> Int { int(v, in: 0...1_000_000_000) }

    static func clamp(_ v: CGFloat, _ range: ClosedRange<CGFloat>, or fallback: CGFloat? = nil) -> CGFloat {
        if v.isNaN { return fallback ?? range.lowerBound }
        return min(max(v, range.lowerBound), range.upperBound)
    }

    /// A number written in an XML attribute or style value; nil when it is not a number.
    static func parse(_ s: String?) -> CGFloat? {
        guard let s, let d = Double(s.trimmingCharacters(in: .whitespaces)), !d.isNaN else { return nil }
        return coordinate(d)
    }

    static func coordinate(_ d: Double) -> CGFloat {
        d.isNaN ? 0 : CGFloat(min(max(d, -maxCoordinate), maxCoordinate))
    }
}
