import Testing

@testable import MitsukeyCore

/// Apple の日本語入力と同じキー操作で、同じ表示になることを確かめる（変換結果は台本で固定）
@Suite struct Choosing {
    /// Apple は最後の2文節をまとめて変えるが、不確かな文節だけを変える
    @Test func spaceWalksSuggestionsThenExpands() {
        var r = doubtfulPark()
        #expect(r.shown == "今日は公園に行く")
        #expect(r.caret == 8..<8)
        #expect(r.s.popup == nil)
        r.pause()
        #expect(r.rows == ["公演に", "講演に", "高遠に"])
        #expect(r.s.popup?.selected == nil)
        #expect(r.s.popup?.offset == 3)
        #expect(r.s.popup?.isFull == false)
        r.key(.space)
        #expect(r.shown == "今日は|[公演に]|行く")
        #expect(r.caret == 3..<6)
        #expect(r.visible == ["*公演に", "講演に", "高遠に"])
        r.key(.space)
        #expect(r.shown == "今日は|[講演に]|行く")
        r.key(.down)
        #expect(r.shown == "今日は|[高遠に]|行く")
        #expect(r.s.popup?.isFull == false)
        var all = r
        all.key(.space)
        #expect(all.shown == "今日は|[コウエンニ]|行く")
        #expect(all.s.popup?.isFull == true)
        #expect(all.visible == ["公演に", "講演に", "高遠に", "*コウエンニ"])
        r.key(.enter)
        #expect(r.s.popup == nil)
        #expect(r.shown == "今日は|[高遠に]|行く")
        #expect(r.inserted == [])
        r.key(.enter)
        #expect(r.inserted == ["今日は高遠に行く"])
        #expect(r.s.isEmpty)
    }

    @Test func singleClauseExpandsToAllCandidates() {
        var r = Rig("機関/きかん", kikan)
        r.type("kikann")
        r.pause()
        #expect(r.rows == ["期間", "帰還", "既刊", "気管"])
        r.keys(.space, .space, .space, .space)
        #expect(r.shown == "[気管]")
        #expect(r.s.popup?.isFull == false)
        // 表示していた「機関」は上の行にあるため、下には重複させない
        r.key(.space)
        #expect(r.s.popup?.isFull == true)
        #expect(r.visible == ["期間", "帰還", "既刊", "気管", "*器官", "キカン"])
        // 末尾では ↓ は止まり、スペースは先頭に戻る
        r.keys(.down, .down, .down)
        #expect(r.shown == "[キカン]")
        r.key(.space)
        #expect(r.shown == "[kikann]")
        #expect(r.visible.first == "*kikann")
    }

    /// ↑ の順番: 表示していた変換、ひらがな、カタカナ、半角カタカナ、全角英字、半角英字
    @Test func upGoesBackToWhatWasShown() {
        var r = Rig("機関/きかん", kikan)
        r.type("kikann")
        r.pause()
        r.key(.space)
        #expect(r.visible == ["*期間", "帰還", "既刊", "気管"])
        r.key(.up)
        #expect(r.shown == "[機関]")
        #expect(r.visible == ["きかん", "*機関", "期間", "帰還", "既刊"])
        r.key(.up)
        #expect(r.shown == "[きかん]")
        #expect(r.visible == ["キカン", "*きかん", "機関", "期間", "帰還"])
        r.key(.up)
        #expect(r.shown == "[キカン]")
        r.key(.up)
        #expect(r.shown == "[ｷｶﾝ]")
        r.key(.up)
        #expect(r.shown == "[ｋｉｋａｎｎ]")
        r.keys(.up, .up)
        #expect(r.shown == "[kikann]")
        #expect(r.visible == ["*kikann", "ｋｉｋａｎｎ", "ｷｶﾝ", "キカン", "きかん"])
        #expect(r.s.popup?.isFull == false)
        // 文字種を変えただけの行は学習しない
        var h = r
        h.keys(.down, .down, .enter, .enter)
        #expect(h.inserted == ["ｷｶﾝ"])
        #expect(h.learned.flatMap { $0 }.allSatisfy { !$0.isConverted })
        r.keys(.down, .down, .down, .down, .down, .enter, .enter)
        #expect(r.inserted == ["機関"])
        // 表示していた変換がカタカナの場合
        var k = Rig("ジェミニ/じぇみに", ["じぇみに": ["Gemini", "gemini"]])
        k.type("jemini")
        k.pause()
        k.key(.space)
        #expect(k.shown == "[Gemini]")
        k.key(.up)
        #expect(k.shown == "[ジェミニ]")
        k.key(.up)
        #expect(k.shown == "[じぇみに]")
    }

    /// 見込みが低く、かなのまま表示していた場合
    @Test func upGoesBackToKanaThatWasShown() {
        var r = Rig("来週/らいしゅう の", ["らいしゅうの": ["来週の", "来秋の"]])
        r.probability = 0.1
        r.type("raisyuuno")
        r.pause()
        #expect(r.shown == "らいしゅうの")
        #expect(r.rows == ["来週の", "来秋の"])
        r.keys(.space, .up)
        #expect(r.shown == "[らいしゅうの]")
        #expect(r.visible == ["ライシュウノ", "*らいしゅうの", "来週の", "来秋の"])
        // 候補で置き換えるのは1か所だけで、ほかはかなのまま
        var k = Rig("計画/けいかく は 把握/はあく し て 私/わたし に", ["してわたしに": ["して渡しに"]])
        k.probability = 0.1
        k.type("keikakuhahaakusitewatasini")
        k.pause()
        #expect(k.shown == "けいかくははあくしてわたしに")
        k.key(.space)
        #expect(k.shown == "[計画は]|はあくしてわたしに")
    }

    @Test func upFromSuggestionReachesKana() {
        var r = doubtfulPark()
        r.pause()
        r.keys(.space, .up)
        #expect(r.shown == "今日は|[公園に]|行く")
        r.key(.up)
        #expect(r.shown == "今日は|[こうえんに]|行く")
        #expect(r.visible == ["コウエンニ", "*こうえんに", "公園に", "公演に", "講演に"])
        r.key(.up)
        #expect(r.shown == "今日は|[コウエンニ]|行く")
    }

    @Test func longListScrollsOneRowAtATime() {
        let all = "星 セイ 生 誠 正 性 聖 世 成 姓 政 精 制".split(separator: " ").map(String.init)
        var r = Rig("せい", ["せい": all])
        r.type("sei")
        r.pause()
        for _ in 0..<8 { r.key(.space) }
        #expect(r.visible == ["星", "セイ", "生", "誠", "正", "性", "聖", "*世", "成"])
        r.keys(.down, .down, .down, .down)
        #expect(r.visible == ["誠", "正", "性", "聖", "世", "成", "姓", "政", "*精"])
        r.keys(.pageDown, .pageUp)
        #expect(r.shown == "[精]")
        for _ in 0..<8 { r.key(.up) }
        #expect(r.visible.prefix(3) == ["生", "*誠", "正"])
        r.keys(.up, .up, .up, .up)
        #expect(r.visible.prefix(3) == ["セイ", "*せい", "星"])
        r.key(.char("4"))
        #expect(r.shown == "[セイ]")
        #expect(r.s.popup == nil)
    }

    /// 候補を選んだ後に、元の文字が残らないこと
    @Test func choosingAfterOpenBracket() {
        var r = Rig("今日/きょう は 「", ["きょうは": ["今日は", "教派", "京は"]])
        r.others["きょうは「"] = [Rig.words("教派/きょうは 「")]
        r.type("kyouha[")
        r.pause()
        #expect(r.rows == ["教派", "京は"])
        r.key(.space)
        #expect(r.shown == "[教派]|「")
        r.eisu()
        #expect(r.inserted == ["教派「"])
    }

    @Test func signsTurnIntoOtherSigns() {
        let signs = ["・": ["・", "…", "‥"], "・・・": ["・・・", "…", "⋯"]]
        var r = Rig("・", signs)
        r.hints["・"] = [Rig.hint(.symbol, "…/・"), Rig.hint(.symbol, "‥/・")]
        r.type("/")
        #expect(r.shown == "・")
        r.key(.space)
        #expect(r.shown == "[…]")
        r.keys(.enter, .enter)
        #expect(r.inserted == ["…"])
        var l = Rig("そう です ね ・・・", signs)
        l.hints["そうですね・・・"] = [Rig.hint(.symbol, "そう です ね …/・・・"), Rig.hint(.symbol, "そう です ね ⋯/・・・")]
        l.type("soudesune///")
        l.pause()
        #expect(l.rows == ["…", "⋯"])
        l.key(.space)
        #expect(l.shown == "そうですね|[…]")
        l.key(.up)
        #expect(l.shown == "そうですね|[・・・]")
        l.key(.down)
        l.eisu()
        #expect(l.inserted == ["そうですね…"])
    }

    /// 候補が閉じていれば、↓ は開くだけで、tab は確定
    @Test func keysDependOnWhetherListIsOpen() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouennniiku")
        r.keys(.left, .enter)
        #expect(r.s.popup == nil)
        r.key(.down)
        #expect(r.chosen == "行く")
        #expect(r.shown == "今日は公園に|[行く]")
        r.key(.end)
        #expect(r.shown == "今日は公園に|[イク]")
        r.key(.home)
        #expect(r.shown == "今日は公園に|[iku]")
        r.keys(.down, .down, .down, .down)
        #expect(r.shown == "今日は公園に|[いく]")
        r.key(.enter)
        r.key(.home)
        #expect(r.shown == "[今日は]|公園にいく")
        r.key(.enter)
        r.key(.tab)
        #expect(r.inserted == ["今日は公園にいく"])
    }

    @Test func clickingSuggestionLoadsTheRest() {
        var r = doubtfulPark()
        r.pause()
        r.run(r.s.choose(2))
        #expect(r.shown == "今日は|[高遠に]|行く")
        r.key(.space)
        #expect(r.s.popup?.isFull == true)
        #expect(r.shown == "今日は|[コウエンニ]|行く")
    }

    @Test func digitChoosesAndClosesList() {
        var r = Rig("機関/きかん", kikan)
        r.type("kikann")
        r.pause()
        r.keys(.space, .space, .space, .space, .space)
        r.key(.char("3"))
        #expect(r.shown == "[既刊]")
        #expect(r.s.popup == nil)
        #expect(r.inserted == [])
        r.key(.enter)
        #expect(r.inserted == ["既刊"])
    }

    @Test func earlySpaceEntersFirstClause() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouennniiku")
        r.key(.space)
        #expect(r.shown == "[今日は]|公園に行く")
        #expect(r.rows == ["きょうは", "今日は", "京は", "キョウハ"])
        #expect(r.chosen == "今日は")
        r.key(.space)
        #expect(r.shown == "[京は]|公園に行く")
    }

    @Test func spaceChangesKanaClause() {
        var r = Rig("きかん", ["きかん": ["きかん", "期間", "機関"]])
        r.type("kikann")
        r.key(.space)
        #expect(r.shown == "[期間]")
        #expect(r.rows == ["きかん", "期間", "機関", "キカン"])
        // ← で選んだ場合は変えない
        var l = Rig("きかん", ["きかん": ["きかん", "期間", "機関"]])
        l.type("kikann")
        l.key(.left)
        #expect(l.shown == "[きかん]")
    }

    @Test func arrowsMoveBetweenClauses() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouennniiku")
        r.key(.left)
        #expect(r.shown == "今日は公園に|[行く]")
        #expect(r.caret == 6..<8)
        #expect(r.rows == ["いく", "行く", "逝く", "往く", "イク"])
        #expect(r.chosen == "行く")
        #expect(r.s.popup?.offset == 6)
        r.key(.left)
        #expect(r.shown == "今日は|[公園に]|行く")
        #expect(r.rows.first == "こうえんに")
        r.keys(.left, .left, .left)
        #expect(r.shown == "[今日は]|公園に行く")
        r.keys(.right, .right, .right, .right)
        #expect(r.shown == "今日は公園に|[行く]")
    }

    @Test func spaceInClauseKeepsSmallWindow() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouennniiku")
        r.keys(.left, .space)
        #expect(r.shown == "今日は公園に|[逝く]")
        #expect(r.s.popup?.isFull == false)
        r.key(.shiftSpace)
        #expect(r.shown == "今日は公園に|[行く]")
    }

    @Test func resizingTouchesOnlyNeighbour() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouennniiku")
        r.keys(.left, .left, .shiftRight)
        #expect(r.shown == "今日は|[公園にい]|九")
        #expect(r.s.popup == nil)
        r.key(.shiftLeft)
        #expect(r.shown == "今日は|[公園に]|行く")
        r.key(.shiftLeft)
        #expect(r.shown == "今日は|[公園]|に行く")
    }

    /// Apple は候補を閉じるだけだが、移動先の文節の候補を出す
    @Test func leftFromSuggestionGoesToPreviousClause() {
        var r = doubtfulPark()
        r.pause()
        r.keys(.space, .left)
        #expect(r.shown == "[今日は]|公演に行く")
        #expect(r.rows == ["きょうは", "今日は", "京は", "キョウハ"])
        r.key(.right)
        #expect(r.shown == "今日は|[公演に]|行く")
        #expect(r.s.popup != nil)
        // 先頭の文節では候補を閉じるだけ
        r.keys(.left, .left)
        #expect(r.shown == "[今日は]|公演に行く")
    }

    /// 句読点や閉じ括弧で終わる場合、スペースは語を、← は記号を選ぶ
    @Test func spaceSelectsTheWordNotTheMark() {
        let lists = ["かいぎ": ["会議", "懐疑"], "「かいぎ": ["「会議", "「懐疑"], "。": ["。", "．"], "」": ["」", "』"]]
        var r = Rig("会議/かいぎ 。", lists)
        r.type("kaigi.")
        r.pause()
        r.key(.space)
        #expect(r.shown == "[会議]|。")
        r.key(.space)
        #expect(r.shown == "[懐疑]|。")
        r.eisu()
        #expect(r.inserted == ["懐疑。"])
        var b = Rig("「 会議/かいぎ 」", lists)
        b.type("[kaigi]")
        b.pause()
        b.keys(.space, .space)
        #expect(b.shown == "[「懐疑]|」")
        var l = Rig("会議/かいぎ 。", lists)
        l.type("kaigi.")
        l.pause()
        l.key(.left)
        #expect(l.shown == "会議|[。]")
        l.key(.left)
        #expect(l.shown == "[会議]|。")
        // 先頭の括弧は、1回目のスペースでは変えない
        var h = Rig("『 会議/かいぎ 」", ["『": ["『", "「"]])
        h.type("{kaigi]")
        h.key(.space)
        #expect(h.shown == "[『]|会議」")
        h.key(.space)
        #expect(h.shown == "[「]|会議」")
        // 再変換でも語を選ぶ
        var k = Rig("会議/かいぎ 。", lists)
        k.type("kaigi.")
        k.eisu()
        k.run(k.s.reconvertLast())
        #expect(k.shown == "[会議]|。")
    }

    @Test func downTakesFirstSuggestion() {
        var r = Rig("機関/きかん", kikan)
        r.type("kikann")
        r.pause()
        r.key(.up)
        #expect(r.shown == "機関")
        r.key(.down)
        #expect(r.shown == "[期間]")
    }

    /// 数字の幅だけが違う候補は、1文節の場合（「3人」）だけサジェストウィンドウに出す
    @Test func widthOfDigitsIsASmallChange() {
        var n = Rig("3時/3じ に 会議/かいぎ", ["3じに": ["3時に", "3次に"]])
        n.others["3じにかいぎ"] = [Rig.words("3次/3じ に 会議/かいぎ")]
        n.type("3jinikaigi")
        n.pause()
        #expect(n.rows == ["3次に"])
    }

    @Test func rightWhileTypingSelectsFirstClause() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouennniiku")
        let shown = r.shown
        r.key(.right)
        #expect(r.shown == "[今日は]|公園に行く")
        #expect(r.shown.filter { !"[]|".contains($0) } == shown)
        r.key(.right)
        #expect(r.shown == "今日は|[公園に]|行く")
    }

    @Test func tabNeedsTheSmallWindow() {
        var r = Rig("会議/かいぎ 。", ["かいぎ": ["会議", "懐疑"]])
        r.type("kaigi.")
        r.pause()
        r.key(.tab)
        #expect(r.shown == "会議。")
        r.key(.space)
        #expect(r.shown == "[会議]|。")
    }

    /// 余分な子音は、候補を選ぶと消え、↑ で元の表示に戻すと復元する
    @Test func strayConsonantIsDroppedWithSuggestion() {
        var r = Rig("会議/かいぎ", ["かいぎ": ["会議", "懐疑"]])
        r.type("kaigik")
        r.pause()
        #expect(r.shown == "会議k")
        #expect(r.rows == ["懐疑"])
        r.key(.space)
        #expect(r.shown == "[懐疑]")
        r.eisu()
        #expect(r.inserted == ["懐疑"])
        var u = Rig("会議/かいぎ", ["かいぎ": ["会議", "懐疑"]])
        u.type("kaigik")
        u.pause()
        u.keys(.space, .up)
        #expect(u.shown == "[会議k]")
    }

    @Test func upWhileTypingDoesNothing() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouennniiku")
        let shown = r.shown
        r.keys(.up, .up)
        #expect(r.shown == shown)
        #expect(r.s.popup == nil)
        r.eisu()
        #expect(r.inserted == ["今日は公園に行く"])
    }

    @Test func returnClosesSmallWindowFirst() {
        var r = Rig("機関/きかん", kikan)
        r.type("kikann")
        r.pause()
        r.key(.space)
        r.key(.enter)
        #expect(r.inserted == [])
        #expect(r.s.popup == nil)
        r.key(.enter)
        #expect(r.inserted == ["期間"])
    }

    @Test func typingAfterChoosingContinuesSentence() {
        var r = Rig("機関/きかん を 見る/みる", kikan)
        r.type("kikann")
        r.pause()
        r.key(.space)
        #expect(r.shown == "[期間]")
        r.type("wo")
        r.pause()
        #expect(r.shown == "期間を")
        #expect(r.s.popup == nil)
        r.type("miru")
        #expect(r.inserted == [])
        #expect(r.shown == "期間を見る")
        #expect(r.s.popup == nil)
        r.eisu()
        #expect(r.inserted == ["期間を見る"])
    }

    /// Apple は句点の後に候補を出さないが、入力後の見直しで間違いに気付くことが多いため出す
    @Test func suggestsAfterPeriod() {
        var r = Rig("雨/あめ です 。", ["あめです": ["雨です", "飴です", "編めです"]])
        r.others["あめです。"] = [Rig.words("飴/あめ です 。")]
        r.type("amedesu.")
        r.pause()
        #expect(r.rows == ["飴です", "編めです"])
        r.key(.space)
        #expect(r.shown == "[飴です]|。")
        r.eisu()
        #expect(r.inserted == ["飴です。"])
    }

    @Test func suggestsWhileWaitingForN() {
        var r = Rig("機関/きかん", kikan)
        r.type("kikan")
        #expect(r.shown == "きかn")
        r.pause()
        #expect(r.rows == ["機関", "期間", "帰還", "既刊"])
        r.key(.space)
        #expect(r.shown == "[機関]")
    }
}

/// 候補が届く前に別のキーを押したら、スペースでの変更を取りやめる
@Suite struct SpaceIntent {
    /// 候補が届く前に → で移動しても、移動先の文節を変えないこと
    @Test func slowListDoesNotChangeTheClauseMovedTo() {
        var r = Rig("これ を する", ["これを": ["これを", "此れを"], "する": ["する", "刷る"]])
        r.type("korewosuru")
        r.isSlow = true
        r.keys(.space, .right)
        r.answer()
        #expect(r.shown == "これを|[する]")
        // 候補が届く前にスペースをもう1回押した場合は、候補を1つずつ進める
        var s = Rig("これ を する", ["これを": ["これを", "此れを"], "する": ["する", "刷る"]])
        s.type("korewosuru")
        s.isSlow = true
        s.keys(.space, .space)
        s.answer()
        #expect(s.shown == "[コレヲ]|する")
    }

    /// 候補が届く前に確定した場合、スペースでの変更を再変換に引き継がない
    @Test func spaceIsForgottenAfterCommitting() {
        var r = Rig("これ を する", ["これを": ["これを", "此れを"]])
        r.type("korewosuru")
        r.isSlow = true
        r.key(.space)
        r.eisu()
        r.isSlow = false
        r.run(r.s.reconvertLast())
        #expect(r.shown == "[これを]|する")
    }
}

/// 余分な子音を入力して停止し、サジェストウィンドウから選んだ後
@Suite struct StrayConsonant {
    private func rig() -> Rig {
        var r = Rig("会議/かいぎ", ["かいぎ": ["会議", "懐疑"]])
        r.type("kaigik")
        r.pause()
        r.key(.space)
        return r
    }

    /// ↑ で元の表示に戻して確定しても、「かいぎ」を「会議k」として学習しない
    @Test func goingBackDoesNotTeachTheStrayLetter() {
        var r = rig()
        r.key(.up)
        #expect(r.shown == "[会議k]")
        r.eisu()
        #expect(r.inserted == ["会議k"])
        let learned = r.learned.last ?? []
        #expect(learned.map(\.surface) == ["会議", "k"])
        #expect(learned.map(\.reading) == ["かいぎ", "k"])
        #expect(!learned.contains { $0.isChosen })
    }

    /// 元の表示に戻した後の入力と削除でも、表記と読みが一致すること
    @Test func goingBackThenTyping() {
        var r = rig()
        r.key(.up)
        r.type("a")
        #expect(r.s.preedit.text == "会議kあ")
        #expect(r.s.reading == "かいぎkあ")
        r.keys(.backspace, .backspace)
        #expect(r.s.preedit.text == "会議")
        #expect(r.s.reading == "かいぎ")
        r.eisu()
        #expect(r.inserted == ["会議"])
        #expect(r.learned.last?.map(\.surface) == ["会議"])
    }

    /// 候補のまま確定すると子音を捨てる（Apple と同じ）
    @Test func takingSuggestionDropsTheStrayLetter() {
        var r = rig()
        r.eisu()
        #expect(r.inserted == ["懐疑"])
        #expect(r.learned.last?.map(\.reading) == ["かいぎ"])
    }
}
