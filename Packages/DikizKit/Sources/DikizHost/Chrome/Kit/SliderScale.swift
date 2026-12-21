// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Model/SliderScale.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: ClosedRange.clamp from SettingsModel.swift comes along.
import Foundation

/// The maths of a slider: range, steps, magnets and rubber band. Positions are fractions of the track.
public struct SliderScale: Equatable, Sendable {
    public var range: ClosedRange<Double>
    public var step: Double
    /// What an arrow key or a wheel notch moves.
    public var keyStep: Double
    /// Values the thumb is drawn to. They get a tick and a haptic tap.
    public var magnets: [Double]
    /// Reach of a magnet as a fraction of the track.
    public var reach: Double

    public init(_ range: ClosedRange<Double>, step: Double, keyStep: Double? = nil, magnets: [Double] = [], reach: Double = 0.035) {
        self.range = range
        self.step = step
        self.keyStep = keyStep ?? step
        self.magnets = magnets.filter(range.contains).sorted()
        self.reach = reach
    }

    /// Every step is a magnet: the thumb moves from stop to stop.
    public static func stops(_ range: ClosedRange<Double>, step: Double) -> SliderScale {
        let count = Int(((range.upperBound - range.lowerBound) / step).rounded())
        return SliderScale(range, step: step, magnets: (0 ... count).map { range.lowerBound + Double($0) * step }, reach: 0.5 / Double(max(count, 1)))
    }

    private var span: Double { range.upperBound - range.lowerBound }

    public func fraction(of value: Double) -> Double { (range.clamp(value) - range.lowerBound) / span }
    public func value(at fraction: Double) -> Double { range.lowerBound + min(1, max(0, fraction)) * span }

    /// The nearest step, or the magnet when the pointer is in its hold.
    public func settle(_ fraction: Double) -> Double {
        if let magnet = holding(fraction) { return magnet }
        return quantised(value(at: fraction))
    }

    /// The magnet that keeps the thumb at this pointer position. The inner half of the reach holds.
    public func holding(_ fraction: Double) -> Double? {
        guard let nearest = nearestMagnet(fraction), abs(fraction - self.fraction(of: nearest)) <= reach * 0.5 else { return nil }
        return nearest
    }

    /// Where the thumb is drawn for a pointer position: it lingers at a magnet and leaves it without a jump.
    /// Outside the reach it is where the pointer is.
    public func pulled(_ fraction: Double) -> Double {
        let inside = min(1, max(0, fraction))
        guard let nearest = nearestMagnet(inside) else { return inside }
        let centre = self.fraction(of: nearest)
        let distance = inside - centre
        let t = abs(distance) / reach
        guard t < 1 else { return inside }
        // Flat at the magnet, and the same position as the pointer at the rim.
        return centre + (distance < 0 ? -1 : 1) * reach * pow(t, 2.2)
    }

    private func nearestMagnet(_ fraction: Double) -> Double? {
        magnets.min { abs(self.fraction(of: $0) - fraction) < abs(self.fraction(of: $1) - fraction) }
    }

    func quantised(_ value: Double) -> Double {
        let steps = ((range.clamp(value) - range.lowerBound) / step).rounded()
        // Decimal steps such as 0.05 would otherwise pile up binary dust (1.4000000000000001).
        return range.clamp(((range.lowerBound + steps * step) * 1e6).rounded() / 1e6)
    }

    /// Keyboard and wheel.
    public func stepped(_ value: Double, by steps: Int) -> Double { quantised(quantised(value) + Double(steps) * keyStep) }

    /// How far something moves past its end when it is pulled `distance` beyond it: quick at first, never past `limit`.
    public static func rubberBand(_ distance: Double, limit: Double) -> Double {
        let d = abs(distance)
        return (distance < 0 ? -1 : 1) * limit * d * 0.55 / (limit + d * 0.55)
    }
}

extension ClosedRange where Bound == Double {
    // From Zembil's SettingsKit/Model/SettingsModel.swift, where the scale's maths found it.
    func clamp(_ value: Double) -> Double { Swift.min(upperBound, Swift.max(lowerBound, value)) }
}
