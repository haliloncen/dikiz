/// A total shared by everything one file makes us keep: bytes, triangles, line segments. Ask before
/// allocating, unpacking or copying. A limit per item is not enough when a file can repeat items.
public struct ByteBudget: Sendable, Equatable {
    public private(set) var left: Int

    public init(_ limit: Int) { left = max(limit, 0) }

    /// Takes `n` from what is left. When it does not fit nothing is taken, so a smaller item can
    /// still follow. Negative amounts (sizes calculated from file values) are refused.
    public mutating func take(_ n: Int) -> Bool {
        guard n >= 0, n <= left else { return false }
        left -= n
        return true
    }
}
