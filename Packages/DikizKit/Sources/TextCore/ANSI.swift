import Foundation

/// ANSI escape sequences in logs: SGR colours/styles are turned into runs; every other escape
/// sequence (cursor movement, OSC titles and links) is removed from the displayed text.
public enum ANSI {
    public enum Color: Equatable, Hashable, Sendable {
        /// 0...255 (0-7 normal, 8-15 bright, 16-231 cube, 232-255 grey).
        case indexed(UInt8)
        case rgb(UInt8, UInt8, UInt8)
    }

    public struct Style: Equatable, Hashable, Sendable {
        public var foreground: Color?
        public var background: Color?
        public var bold = false
        public var dim = false
        public var italic = false
        public var underline = false
        public var inverse = false
        public var strike = false
        public init() {}
        public var isPlain: Bool { self == Style() }
    }

    public struct Run: Equatable, Sendable {
        /// UTF-16 range in the stripped text.
        public var range: NSRange
        public var style: Style
    }

    public struct Result: Sendable {
        public let text: String
        public let runs: [Run]
        public let hadEscapes: Bool
    }

    /// Quick check without allocating.
    public static func containsEscapes(_ text: String) -> Bool {
        text.utf8.contains(0x1B)
    }

    public static func parse(_ text: String) -> Result {
        guard containsEscapes(text) else { return Result(text: text, runs: [], hadEscapes: false) }
        let units = Array(text.utf16)
        let n = units.count
        var out = [UInt16]()
        out.reserveCapacity(n)
        var runs: [Run] = []
        var style = Style()
        var runStart = 0
        func closeRun() {
            let end = out.count
            if end > runStart, !style.isPlain {
                runs.append(Run(range: NSRange(location: runStart, length: end - runStart), style: style))
            }
            runStart = end
        }
        var i = 0
        while i < n {
            let c = units[i]
            if c != 0x1B { out.append(c); i += 1; continue }
            // ESC
            guard i + 1 < n else { i += 1; break }
            let kind = units[i + 1]
            if kind == 0x5B { // CSI: ESC [ params intermediates final(0x40-0x7E)
                var j = i + 2
                var params: [Int] = []
                var current: Int? = nil
                var bad = false
                while j < n, units[j] >= 0x30, units[j] <= 0x3F { // parameter bytes
                    let p = units[j]
                    if p >= 0x30 && p <= 0x39 {
                        current = min(9_999, (current ?? 0) * 10 + Int(p - 0x30))
                    } else if p == 0x3B || p == 0x3A {
                        params.append(current ?? 0); current = nil
                    } else { bad = true }
                    j += 1
                }
                params.append(current ?? 0)
                while j < n, units[j] >= 0x20, units[j] <= 0x2F { j += 1 } // intermediates
                guard j < n else { i = n; break }
                let final = units[j]
                if final == 0x6D, !bad { // 'm' = SGR
                    closeRun()
                    apply(params, to: &style)
                }
                i = j + 1
            } else if kind == 0x5D { // OSC: ESC ] ... BEL or ESC \
                var j = i + 2
                while j < n {
                    if units[j] == 0x07 { j += 1; break }
                    if units[j] == 0x1B, j + 1 < n, units[j + 1] == 0x5C { j += 2; break }
                    j += 1
                }
                i = j
            } else {
                i += 2 // two-byte escape (ESC c, ESC 7, ...)
            }
        }
        closeRun()
        let stripped = String(utf16CodeUnits: out, count: out.count)
        return Result(text: stripped, runs: runs, hadEscapes: true)
    }

    static func apply(_ params: [Int], to style: inout Style) {
        var k = 0
        while k < params.count {
            let p = params[k]
            switch p {
            case 0: style = Style()
            case 1: style.bold = true
            case 2: style.dim = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 7: style.inverse = true
            case 9: style.strike = true
            case 21, 22: style.bold = false; style.dim = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 27: style.inverse = false
            case 29: style.strike = false
            case 30...37: style.foreground = .indexed(UInt8(p - 30))
            case 39: style.foreground = nil
            case 40...47: style.background = .indexed(UInt8(p - 40))
            case 49: style.background = nil
            case 90...97: style.foreground = .indexed(UInt8(p - 90 + 8))
            case 100...107: style.background = .indexed(UInt8(p - 100 + 8))
            case 38, 48:
                var color: Color?
                if k + 2 < params.count, params[k + 1] == 5 {
                    color = .indexed(UInt8(clamping: params[k + 2])); k += 2
                } else if k + 4 < params.count, params[k + 1] == 2 {
                    color = .rgb(UInt8(clamping: params[k + 2]), UInt8(clamping: params[k + 3]), UInt8(clamping: params[k + 4])); k += 4
                } else {
                    k = params.count
                }
                if p == 38 { style.foreground = color } else { style.background = color }
            default: break
            }
            k += 1
        }
    }

    /// sRGB components (0...1) of an indexed colour with the xterm palette for 16...255.
    /// 0...15 are left to the caller's theme (`nil`).
    public static func cubeComponents(_ index: UInt8) -> (Double, Double, Double)? {
        if index < 16 { return nil }
        if index >= 232 {
            let v = Double(8 + Int(index - 232) * 10) / 255
            return (v, v, v)
        }
        let i = Int(index) - 16
        let steps: [Double] = [0, 95, 135, 175, 215, 255]
        return (steps[i / 36] / 255, steps[(i / 6) % 6] / 255, steps[i % 6] / 255)
    }
}
