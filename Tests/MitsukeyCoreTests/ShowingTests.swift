import Testing

@testable import MitsukeyCore

/// Apple の日本語入力と同じキー操作で、同じ表示になることを確かめる（変換結果は台本で固定）
/// 漢字に変換して表示するかの判定
@Suite struct Showing {
    private func rig(_ p: Double) -> Rig {
        var r = Rig("会議/かいぎ に 出る/でる", ["かいぎ": ["会議", "懐疑"], "かいぎにでる": ["会議に出る"]])
        r.probability = p
        return r
    }

    /// 見込みが高ければすぐに、半々なら入力の停止時に漢字を表示する
    @Test func uncertainWordsAppearWhenTypingStops() {
        var sure = rig(0.9)
        sure.type("kaigi")
        #expect(sure.shown == "会議")
        var r = rig(0.5)
        r.type("kaigi")
        #expect(r.shown == "かいぎ")
        r.pause()
        #expect(r.shown == "会議")
        #expect(r.rows == ["懐疑"])
        // 一度表示した漢字は、続きを入力しても戻さない
        r.type("ni")
        #expect(r.shown == "会議に")
        r.key(.enter)
        #expect(r.inserted == ["会議に"])
        var low = rig(0.1)
        low.type("kaigi")
        low.pause()
        #expect(low.shown == "かいぎ")
        #expect(low.rows == ["会議", "懐疑"])
        low.eisu()
        #expect(low.inserted == ["かいぎ"])
        // かなのまま確定したことは学習しない
        #expect(low.learned.flatMap { $0 }.allSatisfy { !$0.isConverted })
        // 停止する前に英数キーで確定したら、最後まで変換する
        var quick = rig(0.1)
        quick.type("kaigi")
        quick.eisu()
        #expect(quick.inserted == ["会議"])
    }

    @Test func shownKanjiStaysUntilReplaced() {
        var j = DisplayJudge()
        func decide(_ p: Double, _ words: [Word]) -> [String] {
            j.weights = .always(p)
            let n = words.reading.count
            return j.decide(
                [Candidate(words: words, score: 0)],
                .flat(n)
            ).map(\.surface)
        }
        #expect(decide(0.9, [Word("クリック", "くりっく")]) == ["クリック"])
        #expect(decide(0.9, [Word("くりっくす", "くりっくす")]) == ["クリック"])
        #expect(decide(0.5, [Word("繰り", "くり"), Word("っくする", "っくする")]) == ["クリック"])
        #expect(decide(0.9, [Word("繰", "く"), Word("りっくすると", "りっくすると")]) == ["繰"])
        // 変換エンジンが、連続したカタカナを分けて返した場合
        j.reset()
        #expect(decide(0.9, [Word("プ", "ぷ"), Word("ロ", "ろ")]) == ["プロ"])
        #expect(decide(0.5, [Word("プ", "ぷ"), Word("ロジ", "ろじ")]) == ["プロ"])
        // 読みの区切りが変わったら残さない
        j.reset()
        #expect(decide(0.9, [Word("橋", "はし")]) == ["橋"])
        #expect(decide(0.9, [Word("はしゃ", "はしゃ")]) == [])
    }

    @Test func pausingInsideSyllableChangesNothing() {
        var r = rig(0.5)
        r.type("kaigin")
        r.pause()
        #expect(r.shown == "かいぎn")
    }

    /// 予測と訂正をオフにしても、漢字と変換候補は表示する
    @Test func worksWithoutSuggestions() {
        var r = rig(0.5)
        r.type("kaigi")
        r.pause()
        let rows = r.rows
        r = rig(0.5)
        r.s.options.predicts = false
        r.s.options.fixesTypos = false
        r.type("kaigi")
        r.pause()
        #expect(r.shown == "会議")
        #expect(r.rows == rows)
    }
}
