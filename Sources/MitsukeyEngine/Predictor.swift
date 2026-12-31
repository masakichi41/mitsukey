import Foundation
import MitsukeyCore

extension ReadingModel {
    /// 確率が sure 以上の続きは長さごとに1つしかないため、最も確率の高い文字だけをたどる
    /// isWanted が false になったら、変換を待たせないよう中断する
    func guess(
        after reading: String, context: String, sure: Double = Prediction.minimumProbability,
        isWanted: () -> Bool = { true }
    )
        -> Prediction.Guess?
    {
        guard stats(reading: reading, context: context) != nil else { return nil }
        var g = Prediction.Guess()
        var sum = 0.0
        var extra = 0
        while !reading.isEmpty, let next = likeliest(isTyped: g.text.isEmpty) {
            sum += next.logp
            if extra == 0, exp(sum) >= sure { g.odds.append(exp(sum)) } else { extra += 1 }
            // 表示できない短い予測は先読みしない
            if extra == 1, !g.isLong { break }
            g.text.append(next.kana)
            guard extra < Prediction.lookahead, isWanted(), extend(next.token) else { break }
        }
        return isWanted() ? g : nil
    }

    /// 計算済みの結果を参照するため、guess の後に呼ぶ
    func isNatural(_ rest: String, from n: Int) -> Bool {
        guard let head = rest.first, !Self.small.contains(head), let p = logp(from: n, tail: rest) else { return false }
        return p.reduce(0, +) / Double(p.count) >= log(Prediction.minimumHistoryProbability)
    }
}
