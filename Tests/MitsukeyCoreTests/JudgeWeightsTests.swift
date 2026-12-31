import Testing

@testable import MitsukeyCore

/// 表示判定の重みと、判定に渡す特徴量の数が合っていること
///
/// 数が合わなくても計算は止まらず、余った分を黙って捨てるため、
/// 重みを作り直したときや特徴量を増減したときの取り違えは、漢字の出方がおかしくなるまで分からない
@Suite struct JudgeWeightsTests {
    /// 判定に渡している特徴量の数
    ///
    /// 特徴量を作る関数は外から呼べないため、位置を1つだけ見る重みに差し替えて数える
    /// 特徴量の次はバイアスの 1 で、その先には何も無いので、
    /// 漢字が表示される最後の位置が特徴量の数になる
    private static let featureCount: Int = {
        let limit = 64
        func shows(_ position: Int) -> Bool {
            var row = [Double](repeating: 0, count: limit + 1)
            row[position] = 1
            var judge = DisplayJudge()
            judge.weights = JudgeWeights(
                mean: .init(repeating: 0, count: limit), scale: .init(repeating: 1, count: limit), hidden: [row],
                out: [20, 0])
            return !judge.decide([Candidate(words: [Word("今日", "きょう")], score: 0)], .flat(3)).isEmpty
        }
        return (0...limit).last(where: shows) ?? -1
    }()

    private static let all: [(name: String, weights: JudgeWeights)] = [("nano", .nano), ("medium", .medium)]

    /// 数え方そのものの確認（上限に届いていたら、数え切れていない）
    @Test func featuresAreCounted() {
        #expect(Self.featureCount > 0)
        #expect(Self.featureCount < 64)
    }

    @Test(arguments: all.map(\.name)) func shapeMatchesTheFeatures(_ name: String) throws {
        let w = try #require(Self.all.first { $0.name == name }).weights
        #expect(w.mean.count == Self.featureCount)
        #expect(w.scale.count == Self.featureCount)
        #expect(!w.hidden.isEmpty)
        // 各行の末尾はバイアス
        for (i, row) in w.hidden.enumerated() { #expect(row.count == Self.featureCount + 1, "hidden[\(i)]") }
        #expect(w.out.count == w.hidden.count + 1)
    }

    /// 0 で割ったり NaN が混ざったりすると、見込みが NaN になり、どの漢字も表示されなくなる
    @Test(arguments: all.map(\.name)) func valuesAreUsable(_ name: String) throws {
        let w = try #require(Self.all.first { $0.name == name }).weights
        #expect(w.scale.allSatisfy { $0 > 0 && $0.isFinite })
        let others = w.mean + w.out + w.hidden.flatMap { $0 }
        #expect(others.allSatisfy { $0.isFinite })
    }

    /// 配布している重みで、見込みが 0 から 1 の範囲に収まること（特徴量が極端な値でも）
    @Test(arguments: all.map(\.name)) func probabilityStaysInRange(_ name: String) throws {
        let w = try #require(Self.all.first { $0.name == name }).weights
        for value in [-1000.0, -1, 0, 1, 1000] {
            let p = w.probability(.init(repeating: value, count: Self.featureCount))
            #expect((0...1).contains(p), "\(value)")
        }
    }
}

/// 読みモデルが使えないとき（読み込み前や、応答が読みより短いとき）の表示
@Suite struct JudgingWithoutReadingModel {
    private let today = [Candidate(words: [Word("今日", "きょう"), Word("は", "は")], score: 0)]

    /// 見込みを計算できないため、2回続けて同じ変換になった漢字だけを表示する
    @Test func showsKanjiConvertedTheSameWayTwice() {
        var j = DisplayJudge()
        #expect(j.decide(today, nil).isEmpty)
        #expect(j.decide(today, nil).map(\.surface) == ["今日"])
        // 読みが伸びても、同じ位置の同じ漢字なら表示を続ける
        let longer = [Candidate(words: today[0].words + [Word("晴れ", "はれ")], score: 0)]
        #expect(j.decide(longer, nil).map(\.surface) == ["今日"])
        #expect(j.decide(longer, nil).map(\.surface) == ["今日", "晴"])
    }

    /// 変換が変わったら数え直す（1回だけ出た変換を表示しない）
    @Test func countsAgainWhenTheConversionChanges() {
        var j = DisplayJudge()
        _ = j.decide(today, nil)
        let other = [Candidate(words: [Word("京", "きょう"), Word("は", "は")], score: 0)]
        #expect(j.decide(other, nil).isEmpty)
        // 元の変換に戻っても、続けて2回になるまでは表示しない
        #expect(j.decide(today, nil).isEmpty)
        #expect(j.decide(today, nil).map(\.surface) == ["今日"])
    }

    /// 読みより短い応答は、位置が足りず見込みを計算できないため、
    /// 読みモデルが無い場合と同じ扱いにする
    @Test func shortStatsAreTreatedAsMissing() {
        var j = DisplayJudge()
        j.weights = .always(0.99)
        #expect(j.decide(today, .flat(3)).isEmpty)
        #expect(j.decide(today, .flat(3)).map(\.surface) == ["今日"])
        // 長さが足りれば、見込みで判定する
        var k = DisplayJudge()
        k.weights = .always(0.99)
        #expect(k.decide(today, .flat(4)).map(\.surface) == ["今日"])
    }

    /// 入力の流れの中でも同じ（「きょう」で1回目、「きょうは」で2回目）
    @Test func typingShowsKanjiOnTheSecondConversion() {
        var r = Rig(park)
        r.s.judge.showsAll = false
        r.type("kyou")
        #expect(r.shown == "きょう")
        r.type("ha")
        #expect(r.shown == "今日は")
    }
}
