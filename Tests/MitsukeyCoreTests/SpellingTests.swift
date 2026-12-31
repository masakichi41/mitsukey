import MitsukeyTestSupport
import Testing

@testable import MitsukeyCore

/// キー入力が分からない読み（予測の続き、再変換）から作るローマ字
@Suite struct Spelling {
    @Test func keysMadeFromReadingAreNatural() {
        func keys(_ reading: String) -> String { RomajiBuffer(spelling: reading).typed }
        #expect(keys("かいぎのしりょうを") == "kaiginosiryouwo")
        #expect(keys("がっこうにいった") == "gakkouniitta")
        #expect(keys("きょうはしゃちょうとじゅんび") == "kyouhashachoutojunnbi")
        #expect(keys("かんい") == "kanni")
        #expect(keys("あっ") == "altu")
        let pieces = "あ い う え お か き く し しゃ しゅ ちょ っ ん な に ゃ ょ ぁ ー ふぁ てぃ じぇ ゔ を 、 。 きょ りゅ っ ん".split(separator: " ").map(
            String.init)
        var dice = Dice(seed: 27)
        for _ in 0..<3000 {
            let reading = (0..<(1 + dice.roll(8))).map { _ in pieces[dice.roll(pieces.count)] }.joined()
            let made = RomajiBuffer(spelling: reading)
            var again = RomajiBuffer(typing: made.typed, fullWidthDigits: false)
            again.flush()
            #expect(made.kana == reading)
            #expect(again.kana == reading, "\(reading) を \(made.typed) と打つと \(again.kana) になる")
        }
    }

    @Test func romanRowAfterTakingPrediction() {
        var r = Rig("会議/かいぎ の")
        r.s.phrases = phrases("会議/かいぎ の 資料/しりょう を 送り/おくり ます")
        r.type("kaigino")
        r.pause()
        r.keys(.tab, .enter, .down, .home)
        #expect(r.chosen == "kaiginosiryouwo")
    }
}
