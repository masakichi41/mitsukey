import MitsukeyCore

extension ReadingModel {
    /// 直した箇所の後ろで比べる文字数（増やしても精度は変わらない）
    static let comparedLength = 3
    /// 計算量を抑えるため、見込みが minimumHope 以上の候補を最大 maximumProbes 件まで調べる
    static let minimumHope = 5.0, maximumProbes = 8

    /// isWanted が false になったら、変換を待たせないよう中断する
    func correction(of typed: String, context: String, isWanted: () -> Bool = { true }) -> Typo.Fix? {
        let original = Array(Typo.reading(of: typed))
        guard let base = stats(reading: String(original), context: context)?.logp else { return nil }
        // 計算済みの分布を使い、直した文字の確率と、元の読みの直後の不自然さで候補を絞る
        var ranked: [(fix: Typo.Fix, hope: Double)] = []
        for f in Typo.fixes(of: typed) {
            let r = Array(f.reading)
            // 末尾の削除や追加は、入力途中と区別できないため対象外
            guard f.head < min(r.count, original.count), let p = logp(from: f.head, tail: String(r[f.head]))?.first
            else { continue }
            let hope = p - base[f.head] + base[(f.head + 1)...].prefix(3).reduce(0) { $0 + max(0, -$1 - 3) }
            if hope >= Self.minimumHope { ranked.append((f, hope)) }
        }
        ranked.sort { $0.hope > $1.hope }
        // 計算を再利用できるよう、後ろを直す候補から順に調べる
        var best: Typo.Fix?
        var second = 0.0
        for (var f, _) in ranked.prefix(Self.maximumProbes).sorted(by: { $0.fix.head > $1.fix.head }) {
            guard isWanted() else { return nil }
            let r = Array(f.reading)
            let extra = min(Self.comparedLength, f.tail)
            guard let p = logp(from: f.head, tail: String(r[f.head..<(r.count - f.tail + extra)])) else { continue }
            f.gain = p.reduce(0, +) - base[f.head..<(original.count - f.tail + extra)].reduce(0, +)
            if f.gain > best?.gain ?? -.infinity {
                second = max(second, best?.gain ?? 0)
                best = f
            } else {
                second = max(second, f.gain)
            }
        }
        guard var fix = best else { return nil }
        fix.lead = fix.gain - second
        return fix
    }
}
