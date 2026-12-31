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

/// 連続する漢字またはカタカナと、対応する読みの範囲
struct Unit: Sendable, Hashable {
    var start: Int, end: Int, surface: String
}

enum Aligner {
    /// 食べました/たべました → (0, 1, 食)
    static func units(_ surface: String, _ reading: String, offset: Int = 0) -> [Unit] {
        if surface == reading { return [] }
        let s = Array(surface)
        let r = Array(reading)
        guard let raw = walk(s, 0, r, 0) else { return [Unit(start: offset, end: offset + r.count, surface: surface)] }
        var out: [Unit] = []
        for u in raw {
            if let l = out.last, l.end == u.start + offset, l.surface.last!.isKatakanaLike,
                u.surface.first!.isKatakanaLike
            {
                out[out.count - 1].end = u.end + offset
                out[out.count - 1].surface += u.surface
            } else {
                out.append(Unit(start: u.start + offset, end: u.end + offset, surface: u.surface))
            }
        }
        return out
    }

    private static func isLiteral(_ c: Character) -> Bool {
        c.isHiraganaLetter || "ー・".contains(c) || c.isBreakPunctuation || c.isKatakanaLetter
    }

    private static func walk(_ s: [Character], _ i: Int, _ r: [Character], _ j: Int) -> [Unit]? {
        if i == s.count { return j == r.count ? [] : nil }
        let c = s[i]
        if isLiteral(c) {
            guard j < r.count, c.hiragana == r[j], let rest = walk(s, i + 1, r, j + 1) else { return nil }
            // 「コーヒー」の「ー」を前のカタカナにつなげる
            let joins = c.isKatakanaLike && (c != r[j] || (i > 0 && s[i - 1].isKatakanaLetter))
            return joins ? [Unit(start: j, end: j + 1, surface: String(c))] + rest : rest
        }
        var k = i
        while k < s.count, !isLiteral(s[k]) { k += 1 }
        let from = k == s.count ? r.count : j + 1
        guard from <= r.count else { return nil }
        for q in from...r.count {
            if let rest = walk(s, k, r, q) { return [Unit(start: j, end: q, surface: String(s[i..<k]))] + rest }
        }
        return nil
    }
}

extension Character {
    fileprivate var v: UInt32 { unicodeScalars.first!.value }
    var isHiraganaLetter: Bool { (0x3041...0x3096).contains(v) }
    var isKatakanaLetter: Bool { (0x30A1...0x30F6).contains(v) }
    var isKatakanaLike: Bool { isKatakanaLetter || self == "ー" }
    var hiragana: Character { isKatakanaLetter ? Character(Unicode.Scalar(v - 0x60)!) : self }
}

/// 中間層が1つの小さなニューラルネットワークの重み
public struct JudgeWeights: Sendable, Codable {
    public var mean: [Double], scale: [Double]
    /// hidden の各行と out の末尾はバイアス
    public var hidden: [[Double]]
    public var out: [Double]

    func probability(_ f: [Double]) -> Double {
        let x = zip(f, zip(mean, scale)).map { ($0 - $1.0) / $1.1 } + [1]
        func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }
        return 1 / (1 + exponential(-dot(out, hidden.map { max(0, dot($0, x)) } + [1])))
    }
}

/// 入力を続けても変わらない見込みが高い漢字だけを選んで表示する
struct DisplayJudge: Sendable {
    var weights = JudgeWeights.nano
    var showThreshold = 0.7, keepThreshold = 0.4
    /// 入力の停止時の基準（低いほど確定結果に近づくが、語の途中では誤変換が見えやすくなる）
    var pausedThreshold = 0.2
    /// 判定せずにすべて表示する（テスト用）
    var showsAll = false
    /// 同じ変換が続いた回数
    private var runs: [Unit: Int] = [:]
    private var visible: [Unit] = []
    private var judged: [(unit: Unit, probability: Double)] = []
    /// 計測用
    var trace: (length: Int, rows: [(Unit, Double, [Double])])?

    init() {}
    mutating func reset() {
        runs = [:]
        visible = []
        judged = []
    }

    /// 変換済みの文節を未確定文字列に戻すとき、表示中の漢字を維持する
    mutating func keep(_ c: Candidate) -> [Unit] {
        reset()
        visible = Self.units(c)
        return visible
    }

    /// 「会議」のように助詞なしで入力を終えた語は見込みが低く出るため、基準を緩める
    mutating func relax() -> [Unit] {
        visible = judged.filter { $0.probability >= pausedThreshold }.map(\.unit)
        return visible
    }

    /// 後ろに文節が続いている、先頭の n 文字だけ基準を緩める
    mutating func relax(upTo n: Int) -> [Unit] {
        let fixed = judged.filter { $0.unit.end <= n && $0.probability >= keepThreshold }.map(\.unit)
        // 「いいて」の途中で表示した「イイ」のように、最新の変換結果に無い表記の確定を防ぐ
        let kept = visible.filter { v in
            !fixed.contains { $0.start < v.end && v.start < $0.end } && (v.end > n || judged.contains { $0.unit == v })
        }
        visible = (fixed + kept).sorted { $0.start < $1.start }
        return visible
    }

    /// 削除した漢字が、同じ長さまで入力し直したときに再表示されるのを防ぐ
    mutating func truncate(to n: Int) {
        visible.removeAll { $0.end > n }
        judged.removeAll { $0.unit.end > n }
        runs = runs.filter { $0.key.end <= n }
    }

    mutating func removeFirst(_ n: Int) {
        func shift(_ u: Unit) -> Unit? {
            u.start >= n ? Unit(start: u.start - n, end: u.end - n, surface: u.surface) : nil
        }
        runs = Dictionary(uniqueKeysWithValues: runs.compactMap { u, c in shift(u).map { ($0, c) } })
        visible = visible.compactMap(shift)
        judged = judged.compactMap { l in shift(l.unit).map { ($0, l.probability) } }
    }

    mutating func decide(_ candidates: [Candidate], _ stats: ReadingStats?) -> [Unit] {
        guard let top = candidates.first else { return [] }
        var spans: [(start: Int, end: Int, word: Word)] = []
        var o = 0
        for w in top.words {
            spans.append((o, o + w.reading.count, w))
            o += w.reading.count
        }
        let k = o
        let units = Self.units(top)
        runs = Dictionary(units.map { ($0, (runs[$0] ?? 0) + 1) }, uniquingKeysWith: { a, _ in a })
        judged = units.map { ($0, 1) }
        if showsAll {
            visible = units
            return units
        }
        guard let stats, stats.next.count >= k, stats.logp.count >= k else {
            // 読みモデルが使えない場合は、2回続けて同じ変換になった漢字だけを表示する
            visible = units.filter { runs[$0]! >= 2 }
            return visible
        }
        if trace != nil { trace = (k, []) }
        let others = candidates.dropFirst().map { Set(Self.units($0)) }
        let gap = candidates.count > 1 ? min(20, top.score - candidates[1].score) : 20
        // この漢字を含む候補の割合（スコアの softmax）
        let odds = candidates.map { exponential($0.score - top.score) }
        let total = odds.reduce(0, +)
        func weigh(_ u: Unit) -> Double {
            (odds[0] + zip(odds.dropFirst(), others).reduce(0) { $1.1.contains(u) ? $0 + $1.0 : $0 }) / total
        }
        judged = units.map { u in
            let f = features(u, k, units, spans, others, gap, weigh(u), stats)
            let p = weights.probability(f)
            trace?.rows.append((u, p, f))
            return (u, p)
        }
        var result = judged.filter {
            $0.probability >= showThreshold || ($0.probability >= keepThreshold && visible.contains($0.unit))
        }
        .map(\.unit)
        // 「クリック → くりっくす → クリックする」のような揺れを防ぐため、表示済みの表記を残す
        let reading = Array(top.reading)
        for v in visible where v.end <= k && !result.contains(where: { $0.start < v.end && v.start < $0.end }) {
            // 「はし」に「ゃ」が続いた場合のように、読みの区切りが変わったら残さない
            if v.end < k, "ぁぃぅぇぉゃゅょゎ".contains(reading[v.end]) { continue }
            result.append(v)
        }
        result.sort { $0.start < $1.start }
        visible = result
        return result
    }

    /// 変換エンジンは「プ|ロジェクト」のように分割することがあるため、連続するカタカナをまとめる
    private static func units(_ c: Candidate) -> [Unit] {
        var o = 0
        var out: [Unit] = []
        for w in c.words {
            defer { o += w.reading.count }
            for u in Aligner.units(w.surface, w.reading, offset: o) {
                if let l = out.last, l.end == u.start, l.surface.last!.isKatakanaLike, u.surface.first!.isKatakanaLike {
                    out[out.count - 1] = Unit(start: l.start, end: u.end, surface: l.surface + u.surface)
                } else {
                    out.append(u)
                }
            }
        }
        return out
    }

    private func features(
        _ u: Unit, _ k: Int, _ units: [Unit], _ spans: [(start: Int, end: Int, word: Word)],
        _ others: [Set<Unit>], _ gap: Double, _ share: Double, _ s: ReadingStats
    ) -> [Double] {
        let i = u.start
        let j = u.end
        let x = s.next[j - 1]
        let z = s.next[k - 1]
        let w = spans.first { j <= $0.end }!
        let after = spans.first { $0.start >= w.end }
        let flag: (Bool) -> Double = { $0 ? 1 : 0 }
        let particle =
            after.map { $0.word.surface == $0.word.reading && "をがはにのでともへやかな、。".contains($0.word.reading.first ?? " ") }
            ?? false
        return [
            Double(min(k - j, 6)), flag(k - j >= 3), Double(min(runs[u] ?? 1, 5)), x.particle, x.end, x.entropy, x.best,
            Double(j - i), Double(u.surface.count), flag(u.surface.contains(where: \.isKatakanaLetter)),
            flag(w.end > j), Double(min(w.end - j, 4)),
            flag(after == nil), flag(particle),
            others.isEmpty ? 1 : Double(others.filter { $0.contains(u) }.count) / Double(others.count), gap,
            Double(min(i, 10)), j > 1 ? s.next[j - 2].particle : 0,
            z.particle, z.entropy, z.best, z.end, k > j ? s.logp[j] : 0, k > j + 1 ? s.logp[j + 1] : 0,
            Double(units.filter { $0.start >= j }.count), s.logp[j - 1], s.logp[i..<j].reduce(0, +) / Double(j - i),
            share, Double(min(k - w.end, 6)),
        ]
    }
}

extension Session {
    /// 計測用
    public struct Judged { public var start: Int, end: Int, surface: String, probability: Double, features: [Double] }

    public mutating func traceJudge() { judge.trace = (0, []) }
    public mutating func takeJudged() -> (length: Int, rows: [Judged]) {
        defer { traceJudge() }
        return (
            judge.trace?.length ?? 0,
            judge.trace?.rows.map {
                Judged(start: $0.start, end: $0.end, surface: $0.surface, probability: $1, features: $2)
            } ?? []
        )
    }
}

/// Foundation に依存しないための指数関数
private func exponential(_ x: Double) -> Double {
    let n = (max(-60, min(60, x)) / 0.6931471805599453).rounded()
    let r = max(-60, min(60, x)) - n * 0.6931471805599453
    var t = 1.0
    var s = 1.0
    for i in 1...14 {
        t *= r / Double(i)
        s += t
    }
    return s * Double(sign: .plus, exponent: Int(n), significand: 1)
}
