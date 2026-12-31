import Testing

@testable import MitsukeyCore

/// サジェストウィンドウに出す行
@Suite struct SuggestionsTests {
    /// 順番: 訂正、変換の候補2件、予測、残りの変換の候補（表示中の変換と読みは除き、4行まで）
    @Test func suggestionsAreOrdered() {
        func c(_ s: String) -> Choice { Choice(s, "よみ") }
        let same = ["会議の", "懐疑の", "かいぎの", "海技の", "快擬の", "回議の", "会議野"].map(c)
        func rows(_ corrected: Choice? = nil, _ predictions: [Choice] = []) -> [String] {
            Suggestions.rows(
                visible: "会議の", reading: "かいぎの", choices: same, corrected: corrected, predictions: predictions
            ).map(\.text)
        }
        #expect(rows() == ["懐疑の", "海技の", "快擬の", "回議の"])
        #expect(rows(nil, [c("会議の資料を"), c("会議の資料を送ります")]) == ["懐疑の", "海技の", "会議の資料を", "会議の資料を送ります"])
        #expect(rows(nil, [c("会議の資料を")]) == ["懐疑の", "海技の", "会議の資料を", "快擬の"])
        #expect(rows(c("会議を")) == ["会議を", "懐疑の", "海技の", "快擬の"])
        #expect(rows(c("会議を"), [c("会議を"), c("会議の資料を")]) == ["会議を", "懐疑の", "海技の", "会議の資料を"])
    }
}
