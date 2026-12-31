import Testing

@testable import MitsukeyCore

private func phrases(_ script: String) -> Phrases {
    var p = Phrases()
    p.add(Rig.words(script).map { Learned($0.surface, $0.reading, isChosen: false) })
    return p
}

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
        var state: UInt64 = 27
        func roll(_ n: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % n
        }
        for _ in 0..<3000 {
            let reading = (0..<(1 + roll(8))).map { _ in pieces[roll(pieces.count)] }.joined()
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
