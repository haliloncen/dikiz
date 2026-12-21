import CoreGraphics
import Foundation

/// A record label ("{Animal|+ name\l+ age\l|+ eat()\l}"): a cell with text, or cells stacked or
/// placed side by side. Every `{ }` level turns the direction, as in Graphviz. Ports are skipped.
struct RecordField {
    var text = ""
    var align = TextAlign.center
    var cells: [RecordField] = []
    var stacked = false
    /// Natural size, set by `measure`.
    var size = CGSize.zero

    static let maxNesting = 64

    /// - stacked: direction of the outermost level (true when `rankdir` is LR or RL).
    static func parse(_ label: String, stacked: Bool, nodeName: String, graphName: String) -> RecordField {
        let chars = Array(label)
        var i = 0
        return level(chars, &i, stacked: stacked, depth: 0, names: (nodeName, graphName))
    }

    private static func level(_ s: [Character], _ i: inout Int, stacked: Bool, depth: Int, names: (String, String)) -> RecordField {
        var out = RecordField(stacked: stacked)
        var text = ""
        var nested: RecordField?
        func finish() {
            if let n = nested { out.cells.append(n) } else {
                let (t, align) = DOTLayout.labelText(text.trimmingCharacters(in: .whitespacesAndNewlines), nodeName: names.0, graphName: names.1)
                out.cells.append(RecordField(text: t, align: align))
            }
            text = ""
            nested = nil
        }
        while i < s.count {
            let ch = s[i]
            i += 1
            switch ch {
            case "\\" where i < s.count:
                // Escaped structure characters are text; other escapes (\n, \l, \N ...) come later.
                if "{}|<> ".contains(s[i]) { text.append(s[i]) } else { text.append(ch); text.append(s[i]) }
                i += 1
            case "<":
                while i < s.count && s[i] != ">" { i += 1 }
                i += 1
            case "|": finish()
            case "{" where depth < maxNesting: nested = level(s, &i, stacked: !stacked, depth: depth + 1, names: names)
            case "}":
                if depth > 0 { finish(); return out }
            case "{": break
            default: text.append(ch)
            }
        }
        finish()
        return out
    }

    /// Sets the natural size of every cell; `measureText` returns the size of one text.
    mutating func measure(_ measureText: (RecordField) -> CGSize) {
        if cells.isEmpty {
            let s = measureText(self)
            size = CGSize(width: s.width + 16, height: s.height + 8)
            return
        }
        for k in cells.indices { cells[k].measure(measureText) }
        let widths = cells.map(\.size.width), heights = cells.map(\.size.height)
        size = stacked ? CGSize(width: widths.max() ?? 0, height: heights.reduce(0, +))
                       : CGSize(width: widths.reduce(0, +), height: heights.max() ?? 0)
    }

    /// Lays the cells out in `r` at their natural sizes; space beyond that is shared in proportion.
    func place(in r: CGRect, divider: (CGPoint, CGPoint) -> Void, text draw: (RecordField, CGRect) -> Void) {
        if cells.isEmpty {
            if !text.isEmpty { draw(self, r) }
            return
        }
        let total = cells.reduce(CGFloat(0)) { $0 + (stacked ? $1.size.height : $1.size.width) }
        let scale = total > 0 ? (stacked ? r.height : r.width) / total : 1
        var at = stacked ? r.minY : r.minX
        for (k, cell) in cells.enumerated() {
            let length = (stacked ? cell.size.height : cell.size.width) * scale
            if k > 0 {
                stacked ? divider(CGPoint(x: r.minX, y: at), CGPoint(x: r.maxX, y: at)) : divider(CGPoint(x: at, y: r.minY), CGPoint(x: at, y: r.maxY))
            }
            cell.place(in: stacked ? CGRect(x: r.minX, y: at, width: r.width, height: length) : CGRect(x: at, y: r.minY, width: length, height: r.height),
                       divider: divider, text: draw)
            at += length
        }
    }
}
