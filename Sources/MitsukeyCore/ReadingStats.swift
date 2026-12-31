/// 読みモデルによる、読みの続きの予測
public struct ReadingStats: Sendable, Equatable, Codable {
    /// i+1 文字目まで読んだ時点での、次の1文字の予測
    public struct Next: Sendable, Equatable, Codable {
        public var end: Double, particle: Double, entropy: Double, best: Double
        public init(end: Double, particle: Double, entropy: Double, best: Double) {
            self.end = end
            self.particle = particle
            self.entropy = entropy
            self.best = best
        }
    }
    public var next: [Next]
    /// それまでの読みに対する i 文字目の対数確率
    public var logp: [Double]
    public init(next: [Next], logp: [Double]) {
        self.next = next
        self.logp = logp
    }
}

extension ReadingStats {
    func removingFirst(_ n: Int) -> ReadingStats {
        ReadingStats(next: Array(next.dropFirst(n)), logp: Array(logp.dropFirst(n)))
    }
}
