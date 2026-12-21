// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Model/Contrast.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: the terminal backdrops (underlay, text over a backdrop) are not ported; lifting against several
// grounds at once, and `mix` is the kit's (the prominent button deepens its fill with it).
import Foundation

/// WCAG contrast of sRGB colours, and lifting a colour until it reads on a background.
enum Contrast {
    /// Below this, text stops being comfortable to read.
    static let comfortable = 7.0

    static func luminance(_ rgb: UInt32) -> Double {
        luminance(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }

    static func luminance(red: Double, green: Double, blue: Double) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    static func ratio(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }

    /// `color`, mixed with as little of `towards` as it takes to reach the contrast.
    static func lifted(_ color: UInt32, on background: UInt32, towards: UInt32, ratio wanted: Double) -> UInt32 {
        lifted(color, on: [background], towards: towards, ratio: wanted)
    }

    /// `color`, mixed with as little of `towards` as it takes to reach the contrast on every one of `grounds` (words that
    /// stand on more than one ground: the wash over a light and a dark desktop, a capsule, a well).
    static func lifted(_ color: UInt32, on grounds: [UInt32], towards: UInt32, ratio wanted: Double) -> UInt32 {
        lifted(color, onLuminances: grounds.map(luminance), towards: towards, ratio: wanted)
    }

    /// The same, for grounds given by their luminance (grounds that are mixes of colours, kept exact).
    static func lifted(_ color: UInt32, onLuminances unders: [Double], towards: UInt32, ratio wanted: Double) -> UInt32 {
        for step in 0 ... 40 {
            let mixed = mix(color, towards, Double(step) / 40)
            let l = luminance(mixed)
            if unders.allSatisfy({ ratio(l, $0) >= wanted }) { return mixed }
        }
        return towards
    }

    /// The worst contrast `color` has on any of `grounds`.
    static func least(_ color: UInt32, on grounds: [UInt32]) -> Double {
        let l = luminance(color)
        return grounds.map { ratio(l, luminance($0)) }.min() ?? 21
    }

    /// `a` with `t` (0 … 1) of `b` mixed in, channel by channel in sRGB (as a fill at that opacity over `a` is drawn).
    static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        [16, 8, 0].reduce(UInt32(0)) { out, shift in
            let x = Double((a >> UInt32(shift)) & 0xFF), y = Double((b >> UInt32(shift)) & 0xFF)
            return out | UInt32((x + (y - x) * t).rounded()) << UInt32(shift)
        }
    }
}
