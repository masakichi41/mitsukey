import Testing

@testable import MitsukeyCore

private func phrases(_ script: String) -> Phrases {
    var p = Phrases()
    p.add(Rig.words(script).map { Learned($0.surface, $0.reading, isChosen: false) })
    return p
}

@Suite struct MixedCorrection {
    /// 訂正の候補を選んで ↑ で戻ると、英語まじりの元の表示に戻る
    @Test func fixOverEnglishMixedTextKeepsWhatWasShown() {
        var r = Rig()
        // 「かいぎのzくぃ」と英字が残る入力ミスを、変換エンジンが「会議のZQI」と返す場合
        let typed = "kaiginozqi"
        r.keyWords = [typed: [KeyWord("会議の", keys: "kaigino"), KeyWord("ZQI", keys: "zqi")]]
        r.s.phrases = phrases("会議/かいぎ の ZQI/zqi の ため に 作り/つくり ました")
        r.fixes[typed] = ("kaiginozai", "会議/かいぎ の 在/ざい")
        r.type(typed)
        r.pause()
        #expect(r.shown == "会議のZQI")
        #expect(r.marks.first == .corrected)
        r.key(.space)
        #expect(r.shown == "[会議の在]")
        r.key(.up)
        #expect(r.shown == "[会議のZQI]")
        r.eisu()
        #expect(r.inserted == ["会議のZQI"])
    }
}

/// 訂正の候補を番号で選んだ後
@Suite struct NumberedCorrection {
    /// 選び直してほかの候補に変えても、読みと表記が一致すること
    @Test func reopeningAfterChoosingByNumber() {
        var r = Rig(
            "今日/きょう は 公園/こうえん 良/い い 区/く",
            ["こうえんいいく": ["公園良い区", "公演良い区", "後援良い区", "講演良い区", "高遠良い区"], "こうえんにいく": ["公園に行く", "公演に行く"]])
        // 入力中に文節が確定しないよう、見込みを下げておく
        r.probability = 0.5
        r.fixes["kyouhakouenniiku"] = ("kyouhakouennniiku", "今日/きょう は 公園/こうえん に 行く/いく")
        r.type("kyouhakouenniiku")
        r.pause()
        #expect(r.marks.first == .corrected)
        // 番号つきの一覧に切り替えて、訂正の候補を番号で選ぶ
        r.key(.space)
        for _ in 0..<10 where r.s.popup?.isFull != true { r.key(.space) }
        #expect(r.s.popup?.isFull == true)
        let n = (r.s.popup?.visibleTexts.firstIndex { $0.contains("ⓘ") } ?? 0) + 1
        r.key(.char(Character("\(n)")))
        #expect(r.s.popup == nil && r.s.preedit.text.hasSuffix("公園に行く"))
        #expect(r.s.reading == "きょうはこうえんにいく")
        // 候補を開き直して、ほかの候補に変える
        r.keys(.space, .space)
        #expect(r.s.reading != nil, "読みと表記が食い違っている: \(r.shown)")
        let shown = r.s.preedit.text
        r.eisu()
        #expect(r.inserted.joined() == shown)
        #expect(r.learned.last?.map(\.reading).joined() == "きょうはこうえんにいく")
    }
}
