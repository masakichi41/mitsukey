/// 再現できる乱数（同じ seed なら、どの環境でも同じ列になる）
public struct Dice: Sendable {
    public var seed: UInt64

    public init(seed: UInt64) { self.seed = seed }

    /// 0 以上 n 未満の数
    public mutating func roll(_ n: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int(seed >> 33) % n
    }
}
