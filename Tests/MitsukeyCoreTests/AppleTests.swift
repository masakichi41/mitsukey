import Foundation
import Testing

@testable import MitsukeyCore

// Apple の日本語入力と同じキー操作で、同じ表示になることを確かめる（変換結果は台本で固定）

private let park = "今日/きょう は 公園/こうえん に 行く/いく"
private let parkLists = [
    "こうえんにいく": ["公園に行く", "公演に行く", "公園にいく"], "こうえんに": ["公園に", "公演に", "講演に", "高遠に"],
    "いく": ["行く", "逝く", "往く"], "きょうは": ["今日は", "京は"], "こうえんにい": ["公園にい"], "く": ["九", "区"], "こうえん": ["公園", "講演"],
    "にいく": ["に行く"],
]
private let kikan = ["きかん": ["機関", "期間", "帰還", "既刊", "気管", "器官"]]
/// 「公園に」の変換が不確かな状態
private func doubtfulPark() -> Rig {
    var r = Rig(park, parkLists)
    r.others["きょうはこうえんにいく"] = [Rig.words("今日/きょう は 公演/こうえん に 行く/いく")]
    r.type("kyouhakouennniiku")
    return r
}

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
        #expect(r.shown == "[今日は]|公園に行く" && r.shown.filter { !"[]|".contains($0) } == shown)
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
        #expect(r.shown == shown && r.s.popup == nil)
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

@Suite struct Undoing {
    @Test func escapeRevertsTailThenAllThenClears() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouenn")
        r.key(.escape)
        #expect(r.shown == "今日は|こうえん")
        #expect(r.caret == 7..<7)
        #expect(!r.s.isEmpty)
        r.key(.escape)
        #expect(r.shown == "きょうはこうえん")
        #expect(r.caret == 8..<8)
        r.key(.escape)
        #expect(r.s.isEmpty)
        #expect(r.inserted == [])
    }

    /// Apple は句読点や英単語も1文節と数えるため、何も起きない回があるが、毎回表示を変える
    @Test func escapeAlwaysChangesSomething() {
        for (mark, key) in [("。", "."), ("、", ","), ("？", "?"), ("！", "!")] {
            var r = Rig("会議/かいぎ \(mark)/\(mark)", [:])
            r.type("kaigi" + key)
            r.key(.escape)
            #expect(r.shown == "かいぎ" + mark)
            r.key(.escape)
            #expect(r.s.isEmpty)
            #expect(r.inserted == [])
        }
        var d = Rig("今日/きょう は 会議/かいぎ です 。", [:])
        d.type("kyouhakaigidesu.")
        d.key(.escape)
        #expect(d.shown == "今日は|かいぎです。")
        d.key(.escape)
        #expect(d.shown == "きょうはかいぎです。")
        d.key(.escape)
        #expect(d.s.isEmpty)
        // 最後の文節が英単語なら、戻すかなが無いため全体を戻す
        var g = Rig(park, parkLists)
        g.type("kyouhaGitHub")
        g.key(.escape)
        #expect(g.shown == "きょうはGitHub")
        g.key(.escape)
        #expect(g.s.isEmpty)
    }

    /// 1回押しただけで入力をすべて失わないこと
    @Test func escapeNeverClearsAtOnce() {
        var kana = Rig()
        kana.type("sou")
        kana.key(.escape)
        #expect(kana.shown == "そう")
        kana.key(.escape)
        #expect(kana.s.isEmpty)
        var one = Rig()
        one.type("GitHub")
        one.key(.escape)
        #expect(one.shown == "GitHub")
        var done = one
        done.eisu()
        #expect(done.inserted == ["GitHub"])
        one.key(.escape)
        #expect(one.s.isEmpty)
        for end in [Key.char("."), .space] {
            var d = Rig()
            d.type("GitHub")
            d.key(end)
            let text = d.s.preedit.text
            d.key(.escape)
            #expect(d.s.preedit.text == text)
            d.key(.escape)
            #expect(d.s.isEmpty)
        }
    }

    /// Apple は文全体をかなに戻すが、押し間違いで変換を失わないよう、選択前の文に戻す
    @Test func escapeWhileChoosingReturnsToTheSentence() {
        for keys: [Key] in [
            [.left], [.space], [.space, .space, .right, .space], [.left, .shiftLeft], [.space, .enter],
            [.left, .script(.katakana)],
        ] {
            var r = Rig(park, parkLists)
            r.type("kyouhakouennniiku")
            r.pause()
            let text = r.shown
            keys.forEach { r.key($0) }
            r.key(.escape)
            #expect(r.shown == text)
            #expect(r.caret == 8..<8)
            #expect(r.s.popup == nil)
            // 停止しても、サジェストウィンドウは再表示しない
            r.pause()
            #expect(r.s.popup == nil)
            var done = r
            done.eisu()
            #expect(done.inserted == ["今日は公園に行く"])
            r.keys(.escape, .escape)
            #expect(r.shown == "きょうはこうえんにいく")
            r.key(.escape)
            #expect(r.s.isEmpty)
        }
        // 戻した後も、続きを変換できる
        var on = Rig(park, parkLists)
        on.type("kyouhakouennni")
        on.keys(.left, .escape)
        on.type("iku")
        #expect(on.shown == "今日は公園に行く")
    }

    @Test func cursorMovesInRevertedKana() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouenn")
        r.key(.escape)
        r.key(.left)
        #expect(r.caret == 6..<6)
        r.keys(.left, .left)
        #expect(r.caret == 4..<4)
        r.type("m")
        #expect(r.shown == "今日は|こmうえん")
        #expect(r.caret == 5..<5)
        r.type("o")
        #expect(r.shown == "今日は|こもうえん")
        #expect(r.caret == 5..<5)
        r.key(.enter)
        #expect(r.inserted == ["今日はこもうえん"])
    }

    @Test func typingAfterEscapeKeepsKana() {
        var r = Rig(park, parkLists)
        r.type("kyouha")
        r.key(.escape)
        #expect(r.shown == "きょうは")
        r.type("kouenn")
        #expect(r.shown == "きょうは公園")
        r.pause()
        #expect(r.s.popup?.offset == 4)
    }

    @Test func deleteRevertsOnlyLastClause() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouennni")
        r.key(.backspace)
        #expect(r.shown == "今日は|こうえん")
        r.key(.backspace)
        #expect(r.shown == "今日は|こうえ")
        #expect(r.caret == 6..<6)
        r.type("nn")
        #expect(r.shown == "今日は公園")
        for _ in 0..<4 { r.key(.backspace) }
        #expect(r.shown == "今日は")
        r.key(.backspace)
        #expect(r.shown == "きょう")
        for _ in 0..<3 { r.key(.backspace) }
        #expect(r.s.isEmpty)
    }

    @Test func deleteRemovesPendingLetterFirst() {
        var r = Rig("機関/きかん")
        r.type("kikak")
        r.key(.backspace)
        #expect(r.shown == "きか")
        r.key(.backspace)
        #expect(r.shown == "き")
        // 停止しても、続きを入力するまで漢字に変えない
        var p = Rig("気/き か")
        p.probability = 0.5
        p.type("kikak")
        p.key(.backspace)
        p.pause()
        #expect(p.shown == "きか")
        p.eisu()
        #expect(p.inserted == ["きか"])
    }

    @Test func deleteWhileChoosing() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouennniiku")
        r.keys(.left, .backspace)
        #expect(r.shown == "今日は公園に|い")
        #expect(r.s.popup == nil)
    }
}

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
                ReadingStats(
                    next: .init(repeating: .init(end: 0, particle: 0, entropy: 0, best: 0), count: n),
                    logp: .init(repeating: 0, count: n))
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

@Suite struct Committing {
    @Test func eisuCommitsFinalConversion() {
        var r = Rig(park, parkLists)
        r.isSlow = true
        r.type("kyouhakouenn")
        // 依頼済みなので、重ねて依頼せずに待つ
        let missing = r.s.prepareToCommit()
        #expect(!missing.isReady)
        #expect(missing.effects == [])
        r.answer()
        let ready = r.s.prepareToCommit()
        #expect(ready.isReady)
        r.eisu()
        #expect(r.inserted == ["今日は公園"])
    }

    @Test func eisuWithoutResultCommitsKana() {
        var r = Rig(park)
        r.isSlow = true
        r.type("kyouha")
        r.eisu()
        #expect(r.inserted == ["きょうは"])
        #expect(r.s.isEmpty)
    }

    /// 末尾の n だけは「ん」にする
    @Test func returnCommitsWhatIsVisible() {
        var r = Rig(park, parkLists)
        r.type("kouen")
        r.key(.enter)
        #expect(r.inserted == ["こうえん"])
    }

    @Test func fifthClauseCommitsFirst() {
        var r = Rig("今日/きょう は いい/いい 天気/てんき な ので 友達/ともだち と 公園/こうえん で 遊ぶ/あそぶ")
        r.type("kyouhaiitennkinanodetomodatito")
        #expect(r.inserted == [])
        r.type("kouen")
        #expect(r.inserted == [])
        r.type("n")
        #expect(r.inserted == ["今日は"])
        #expect(r.shown == "いい天気なので友達と公園")
        r.type("deaso")
        #expect(r.inserted == ["今日は"])
        #expect(r.shown == "いい天気なので友達と公園であそ")
        r.type("bu")
        #expect(r.inserted == ["今日は", "いい"])
        #expect(r.shown == "天気なので友達と公園で遊ぶ")
        r.eisu()
        #expect(r.inserted == ["今日は", "いい", "天気なので友達と公園で遊ぶ"])
        #expect(r.learned.count == 1)
        #expect(r.learned[0].map(\.surface).joined() == "今日はいい天気なので友達と公園で遊ぶ")
        #expect(r.s.context == "今日はいい天気なので友達と公園で遊ぶ")
    }

    @Test func reconvertsLastPiece() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouennniiku")
        r.eisu()
        r.run(r.s.reconvertLast())
        #expect(r.takenBack == ["今日は公園に行く"])
        #expect(r.shown == "[今日は]|公園に行く")
        #expect(r.chosen == "今日は")
        #expect(r.s.context == "")
        r.keys(.right, .space, .enter, .enter)
        #expect(r.inserted.last == "今日は公演に行く")
        var l = Rig("今日/きょう は いい/いい 天気/てんき な ので 友達/ともだち と 公園/こうえん で 遊ぶ/あそぶ")
        l.type("kyouhaiitennkinanodetomodatitokouenndeasobu")
        l.key(.enter)
        l.run(l.s.reconvertLast())
        #expect(l.takenBack == ["天気なので友達と公園で遊ぶ"])
    }

    @Test func reconvertsSelection() {
        var r = Rig("", ["こうえん": ["公園", "講演"]])
        r.run(r.s.reconvert([Word("公園", "こうえん")], left: "今日は"))
        #expect(r.shown == "[公園]")
        #expect(r.caret == 0..<2)
        #expect(r.rows == ["こうえん", "公園", "講演", "コウエン"])
        #expect(r.chosen == "公園")
        #expect(r.s.context == "今日は")
        r.keys(.space, .enter, .enter)
        #expect(r.inserted == ["講演"])
        // 読みからローマ字にも変換できる
        r.run(r.s.reconvert([Word("公園", "こうえん")], left: ""))
        r.key(.script(.roman))
        #expect(r.shown == "[kouenn]")
    }

    @Test func idleSpaces() {
        var r = Rig()
        r.key(.space)
        r.key(.shiftSpace)
        #expect(r.inserted == ["\u{3000}", " "])
        // 未入力なら、ほかのキーはアプリに渡す
        for k in [Key.enter, .backspace, .left, .escape, .script(.katakana)] {
            let consumed = r.key(k)
            #expect(!consumed)
        }
    }
}

@Suite struct Scripts {
    @Test func functionKeysChangeWhole() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouenn")
        r.key(.script(.katakana))
        #expect(r.shown == "キョウハコウエン")
        r.key(.script(.hiragana))
        #expect(r.shown == "きょうはこうえん")
        r.key(.script(.wideRoman))
        #expect(r.shown == "ｋｙｏｕｈａｋｏｕｅｎｎ")
        r.key(.script(.roman))
        #expect(r.shown == "kyouhakouenn")
        #expect(r.caret == 12..<12)
    }

    /// 学習すると、次の「きょうは」が「キョウハ」になる
    @Test func changingScriptIsNotLearned() {
        var r = Rig(park, parkLists)
        r.type("kyouha")
        r.key(.script(.katakana))
        r.key(.enter)
        #expect(r.inserted == ["キョウハ"])
        #expect(r.learned.joined().filter(\.isConverted).isEmpty)
        // 文字種の変更後に候補から選び直した場合は学習する
        r.type("kyouha")
        r.key(.left)
        r.key(.script(.katakana))
        r.keys(.space, .space)
        r.keys(.enter, .enter)
        #expect(r.learned.last!.contains { $0.isChosen && $0.isConverted })
    }

    @Test func functionKeysChangeFocusedClause() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouenn")
        r.keys(.left, .script(.katakana))
        #expect(r.shown == "今日は|[コウエン]")
        #expect(r.s.popup == nil)
        r.key(.enter)
        #expect(r.inserted == ["今日はコウエン"])
    }

    @Test func typingContinuesAfterFunctionKey() {
        var r = Rig(park, parkLists)
        r.type("kyou")
        r.key(.script(.katakana))
        r.type("ha")
        #expect(r.shown == "キョウは")
        #expect(r.caret == 4..<4)
    }

    @Test func capitalStartsLatin() {
        var r = Rig(park)
        r.type("kyouhaGitHubwotukau")
        #expect(r.shown == "今日はGitHubwotukau")
        r.pause()
        #expect(r.s.popup == nil)
        r.key(.space)
        #expect(r.shown == "今日はGitHubwotukau ")
        r.key(.enter)
        #expect(r.inserted == ["今日はGitHubwotukau "])
    }

    /// 変換エンジンが半角で返しても、記号は入力時の幅を保つ（数字や英字の直後は半角）
    @Test func symbolsKeepTypedWidth() {
        var r = Rig("愛:/あい： は")
        r.type("ai:")
        r.pause()
        #expect(r.shown == "愛：")
        r.type("ha")
        r.pause()
        #expect(r.shown == "愛：は")
        r.eisu()
        #expect(r.inserted == ["愛：は"])
        #expect(Rig.words("3/3 +/＋ 4/4 は").withTypedWidths.surface == "3+4は")
        #expect(Rig.words("mail/mail @/＠ 例/れい").withTypedWidths.surface == "mail@例")
        #expect(Rig.words("田中/たなか &/＆ 佐藤/さとう").withTypedWidths.surface == "田中＆佐藤")
        #expect(Rig.words("１０/10 時/じ").withTypedWidths.surface == "10時")
        #expect(Rig.words("C++/しーぷらぷら").withTypedWidths.surface == "C++")
    }

    @Test func symbolsAndDigits() {
        var r = Rig()
        r.type("/[]~!?-,.")
        #expect(r.shown == "・「」〜！？ー、。")
        var h = Rig()
        h.type("2026")
        #expect(h.shown == "2026")
        var f = Rig()
        f.s.options.fullWidthDigits = true
        f.type("2026")
        #expect(f.shown == "２０２６")
        f.key(.keypad("5"))
        #expect(f.shown == "２０２６5")
    }

    /// 幅は設定で選ぶものなので、Apple と違い、文の候補より後ろに出す
    @Test func otherDigitWidthIsOffered() {
        var r = Rig("3人/3にん", ["3にん": ["3人", "3任"]])
        r.type("3ninn")
        #expect(r.shown == "3人")
        r.pause()
        #expect(r.rows == ["3任", "３人"])
        var w = Rig("3人/３にん", ["３にん": ["3人", "三人"]])
        w.s.options.fullWidthDigits = true
        w.type("3ninn")
        #expect(w.shown == "３人")
        w.pause()
        #expect(w.rows == ["三人", "3人"])
    }

    @Test func punctuationInsideNumbers() {
        func steps(_ t: String, wide: Bool = true) -> [String] {
            var r = Rig()
            r.s.options.fullWidthDigits = wide
            return t.map {
                r.type(String($0))
                return r.shown
            }
        }
        #expect(steps("1.5b") == ["１", "１。", "１.５", "１.５b"])
        #expect(steps("1,000") == ["１", "１、", "１、０", "１、００", "１,０００"])
        #expect(steps("10:30").last == "１０：３０")
        // 数字の間の - は長音にしない
        #expect(steps("3-4") == ["３", "３ー", "３−４"])
        #expect(steps("090-1234", wide: false).last == "090-1234")
        #expect(steps("a-1", wide: false).last == "あー1")
        #expect(steps("10:30", wide: false).last == "10:30")
        #expect(steps("3.14", wide: false).last == "3.14")
        #expect(steps("a.5", wide: false).last == "あ。5")
    }

    /// Apple では「いPhone」「まcOS」になる入力を、英字にする
    @Test func latinWordsStartingInLowercase() {
        for w in ["iPhone", "eSIM", "macOS", "gitHub"] {
            var r = Rig()
            r.type(w)
            #expect(r.shown == w)
            r.key(.enter)
            #expect(r.inserted == [w])
        }
        // 日本語の後の大文字では、前の読みを英字にしない
        var r = Rig("新しい/あたらしい")
        r.type("atarasiiPC")
        #expect(r.shown == "新しいPC")
    }

    @Test func addressesTurnIntoLatin() {
        var r = Rig()
        r.type("http://a")
        #expect(r.shown == "http://a")
        r.type("www.b")
        #expect(r.shown == "http://awww.b")
    }

    @Test func lowercaseEnglish() {
        var r = Rig(park, ["かう": ["買う", "飼う"]])
        r.keyWords["macbook"] = [KeyWord("MacBook", keys: "macbook")]
        r.keyWords["macbookwo"] = [KeyWord("MacBook", keys: "macbook"), KeyWord("を", keys: "wo")]
        r.keyWords["macbookwokau"] = r.keyWords["macbookwo"]! + [KeyWord("買う", keys: "kau")]
        r.type("macboo")
        #expect(r.shown == "まcぼお")
        r.type("k")
        #expect(r.shown == "MacBook")
        r.type("w")
        #expect(r.shown == "MacBookw")
        r.type("okau")
        #expect(r.shown == "MacBookを買う")
        r.key(.left)
        #expect(r.shown == "MacBookを|[買う]")
        r.key(.left)
        #expect(r.shown == "[MacBookを]|買う")
        #expect(r.rows.contains("macbookを"))
        r.eisu()
        #expect(r.inserted == ["MacBookを買う"])
    }
}

/// かなとしても読める英単語（issue → いっすえ）
@Suite struct KanaReadableEnglish {
    @Test func issueBecomesEnglish() {
        var r = Rig("後で/あとで いっすえ")
        r.english = ["issue": "issue"]
        r.type("atodeissu")
        #expect(r.shown == "後でいっす")
        r.type("e")
        #expect(r.shown == "アトデissue")
        r.type("w")
        #expect(r.shown == "アトデissuew")
        r.type("ota")
        #expect(r.shown == "アトデissueヲタ")
        r.eisu()
        #expect(r.inserted == ["アトデissueヲタ"])
    }

    /// 「くらばせたい」に英単語の base が含まれていても、英語にしない
    @Test func accidentalMatchStaysJapanese() {
        #expect(EnglishWords.occurs(in: "kurabasetai"))
        #expect(!EnglishWords.occurs(in: "kyouhakouennniiku"))
        var r = Rig("暗/くら ば せ たい", ["くらばせたい": ["暗ばせたい", "鞍ばせたい"]])
        r.type("kurabasetai")
        #expect(r.shown == "暗ばせたい")
        r.pause()
        #expect(r.rows == ["鞍ばせたい"])
        r.key(.space)
        #expect(r.shown == "[鞍ばせたい]")
        r.eisu()
        #expect(r.inserted == ["鞍ばせたい"])
    }

    /// 「買った」が kat と ta に分かれて届いても、読みは「かった」にする
    @Test func doubledConsonantsKeepTheirReading() {
        var r = Rig()
        r.keyWords["issuewokatta"] = [
            KeyWord("issue", keys: "issue"), KeyWord("を", keys: "wo"), KeyWord("買っ", keys: "kat"),
            KeyWord("た", keys: "ta"),
        ]
        r.type("issuewokatta")
        #expect(r.shown == "issueを買った")
        r.eisu()
        #expect(r.learned.last?.map(\.reading) == ["issue", "を", "かっ", "た"])
    }

    /// 変換結果が届く前のスペースや英数キーは、英語の判定を待ってから処理する
    @Test func waitsForTheAnswer() {
        var r = Rig()
        r.english = ["issue": "issue"]
        r.isSlow = true
        r.type("issuewo")
        r.key(.space)
        #expect(r.s.isWaiting)
        r.answer()
        #expect(r.shown == "[issueを]")
        var e = Rig()
        e.english = ["issue": "issue"]
        e.isSlow = true
        e.type("issuewo")
        let p = e.s.prepareToCommit()
        #expect(!p.isReady)
        e.answer()
        e.eisu()
        #expect(e.inserted == ["issueを"])
    }

    /// 届いていても、表示していない変換は使わない
    @Test func returnCommitsVisibleMixedText() {
        var r = Rig()
        r.keyWords = [
            "githubnoki": [KeyWord("GitHub", keys: "github"), KeyWord("の", keys: "no"), KeyWord("木", keys: "ki")],
            "githubnokik": [KeyWord("GitHub", keys: "github"), KeyWord("の", keys: "no"), KeyWord("菊", keys: "kik")],
        ]
        r.type("githubnoki")
        #expect(r.shown == "GitHubの木")
        r.type("k")
        #expect(r.shown == "GitHubの木k")
        r.key(.enter)
        #expect(r.inserted == ["GitHubの木k"])
        // nn で入力し終えた「ん」は、待たずに表示する
        var n = Rig()
        n.keyWords = [
            "githubnozenn": [KeyWord("GitHub", keys: "github"), KeyWord("の", keys: "no"), KeyWord("禅", keys: "zenn")]
        ]
        n.type("githubnozenn")
        #expect(n.shown == "GitHubの禅")
        n.key(.enter)
        #expect(n.inserted == ["GitHubの禅"])
    }

    @Test func longMixedTextCommitsFromTheHead() {
        var r = Rig()
        r.english = ["issue": "issue", "github": "GitHub", "macbook": "MacBook"]
        r.type("githubnoissuewomacbooknoissuewogithubnoissuewo")
        #expect(r.inserted.count >= 1)
        #expect(r.shown.count < 40)
        r.eisu()
        #expect(r.inserted.joined() == "GitHubノissueヲMacBookノissueヲGitHubノissueを")
    }

    /// 英単語を含む文節は、かなに戻さず1文字ずつ消す
    @Test func deleteKeepsEarlierPieces() {
        var r = Rig()
        r.english = ["github": "GitHub", "issue": "issue"]
        r.type("githubnoissue")
        #expect(r.shown == "GitHubノissue")
        r.key(.backspace)
        #expect(r.shown == "GitHubノissu")
        r.type("e")
        #expect(r.shown == "GitHubノissue")
        for _ in 0..<5 { r.key(.backspace) }
        #expect(r.shown == "GitHubノ")
        r.key(.backspace)
        #expect(r.shown == "GitHub")
        r.key(.backspace)
        #expect(r.shown == "GitHu")
        r.eisu()
        #expect(r.inserted == ["GitHu"])
    }
}

/// 不具合の再発防止
@Suite struct Fixed {
    @Test func deletedKanjiDoesNotReturn() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouenn")
        r.isSlow = true
        r.key(.backspace)
        r.type("i")
        #expect(r.shown == "今日はこうえい")
        r.key(.enter)
        #expect(r.inserted == ["今日はこうえい"])
        var q = Rig("橋/はし を")
        q.type("hasi")
        q.isSlow = true
        q.keys(.backspace)
        q.type("sya")
        #expect(q.shown == "はしゃ")
    }

    @Test func addressKeepsJapaneseBeforeIt() {
        var r = Rig("これ は")
        r.type("korehahttp:")
        #expect(r.shown == "これはhttp:")
        r.type("//a.jp")
        r.key(.enter)
        #expect(r.inserted == ["これはhttp://a.jp"])
        var q = Rig("今日/きょう は 、")
        q.type("kyouha,www.")
        #expect(q.shown == "今日は、www.")
    }

    /// 英字をかなに戻した状態で候補を開いても、クラッシュしないこと
    @Test func openingRevertedLatin() {
        for k in [Key.down, .tab, .shiftSpace, .pageUp] {
            var r = Rig()
            r.type("GitHub")
            r.keys(.down, .escape, k)
            #expect(r.shown == "[GitHub]")
            r.eisu()
            #expect(r.inserted == ["GitHub"])
        }
    }

    @Test func latinModeDropsMixedResult() {
        var r = Rig()
        r.keyWords["sxe"] = [KeyWord("s", keys: "s"), KeyWord("ぇ", keys: "xe")]
        r.type("sxepA")
        r.key(.left)
        r.type("si")
        #expect(r.shown == "sxepsiA")
        #expect(r.caret == 6..<6)
    }

    @Test func pendingConsonantStaysAtTheEnd() {
        var r = Rig(park, parkLists)
        r.type("kyouhak")
        r.key(.space)
        #expect(r.shown == "[京は]|k")
        r.eisu()
        #expect(r.inserted == ["京はk"])
        var l = Rig(park, parkLists)
        l.type("kyouhakouennniikut")
        l.key(.left)
        #expect(l.shown == "今日は公園に|[行く]|t")
    }

    /// 変換結果が届く前に変換済みに移した文節も、英数キーでは変換してから確定する
    @Test func unresolvedHeadIsConvertedAtCommit() {
        var r = Rig(park, parkLists)
        r.isSlow = true
        r.type("kyouhaGit")
        #expect(r.shown == "きょうはGit")
        let p = r.s.prepareToCommit()
        #expect(!p.isReady)
        r.answer()
        r.eisu()
        #expect(r.inserted == ["今日はGit"])
        // 応答が無かった変換は、次の入力時に再度依頼する
        var q = Rig(park, parkLists)
        q.isSlow = true
        q.type("kyouhaGit")
        for e in q.pending { q.s.unanswered(e) }
        q.pending = []
        q.isSlow = false
        q.key(.shiftTap)
        q.type("wo")
        #expect(q.shown == "今日はGitを")
    }

    @Test func judgeForgetsDeletedKanji() {
        // 漢字の見込みが高くても低くても、消した「公園」の判定を残さない
        for p in [0.9, 0.5] {
            var r = Rig(park, parkLists)
            r.probability = p
            r.type("kyouhakouenn")
            r.pause()
            r.key(.backspace)
            r.type("i")
            #expect(r.shown == "今日はこうえい", "\(p)")
            r.key(.enter)
            #expect(r.inserted == ["今日はこうえい"], "\(p)")
        }
    }

    /// 入力途中のカタカナ（いいて → イイ手）が、変換が変わった後も残って確定されないこと
    @Test func staleKatakanaIsNotCommitted() {
        var j = DisplayJudge()
        j.weights = .always(0.9)
        func stats(_ n: Int) -> ReadingStats {
            ReadingStats(
                next: .init(repeating: .init(end: 0, particle: 0, entropy: 0, best: 0), count: n),
                logp: .init(repeating: 0, count: n))
        }
        #expect(
            j.decide([Candidate(words: [Word("イイ", "いい"), Word("手", "て")], score: 0)], stats(3)).map(\.surface) == [
                "イイ", "手",
            ])
        // 入力中は表示の揺れを防ぐために残し、文節の確定時に最新の変換に合わせる
        let now = Candidate(words: [Word("いい", "いい"), Word("天気", "てんき"), Word("な", "な"), Word("ので", "ので")], score: 0)
        #expect(j.decide([now], stats(8)).map(\.surface) == ["イイ", "天気"])
        #expect(j.relax(upTo: 2).map(\.surface) == ["天気"])
    }

    /// delete で残った「っ」や「ん」が、続きの文字とつながって別の文字にならないこと
    @Test func leftoverSmallTsuKeepsItsReading() {
        for (keys, more, kana) in [("hatta", "ha", "はっは"), ("kanka", "a", "かんあ"), ("kitte", "i", "きっい")] {
            var r = Rig()
            r.english = ["zeta": "ZETA"]
            r.type(keys)
            r.key(.backspace)
            r.type(more + "zeta")
            r.eisu()
            #expect(r.inserted.joined().hiragana == kana + "ZETA")
        }
    }

    /// 届かない変換を待ち続けないこと
    @Test func deletingAfterEnglishStillGetsReady() {
        var r = Rig()
        r.english = ["issue": "issue"]
        r.type("issuek")
        r.key(.backspace)
        #expect(r.s.prepareToCommit().isReady)
        r.eisu()
        #expect(r.inserted == ["issue"])
        var q = Rig("この")
        q.english = ["issue": "issue"]
        q.type("konoissue")
        q.isSlow = true
        q.type("no")
        q.key(.backspace)
        q.isSlow = false
        q.answer()
        q.eisu()
        #expect(q.inserted.joined().hiragana == "このissue")
    }

    /// 「こんてぃにゅー」から変換した continue は、通常の語と同じに扱う
    @Test func englishFromKatakanaKeepsItsCandidates() {
        let lists = ["こんてぃにゅー": ["continue", "コンティニュー", "Continue"]]
        var r = Rig("continue/こんてぃにゅー", lists)
        r.type("konthinyu-")
        #expect(r.shown == "continue")
        r.key(.left)
        #expect(r.rows == ["こんてぃにゅー", "continue", "コンティニュー", "Continue"])
        r.eisu()
        r.run(r.s.reconvertLast())
        #expect(r.rows.count == 4)
        var d = Rig("continue/こんてぃにゅー する", lists)
        d.type("konthinyu-")
        d.key(.backspace)
        #expect(d.shown == "こんてぃにゅ")
    }

    /// 待ち時間の上限を過ぎた英語まじりの文節が、続きの入力でかなに戻らないこと
    @Test func givenUpEnglishKeepsItsSpelling() {
        var r = Rig()
        r.english = ["issue": "issue"]
        r.type("issuewo")
        r.isSlow = true
        r.type("miru")
        r.key(.left)
        r.expireWait()
        #expect(r.shown.contains("issue"))
        r.isSlow = false
        r.type("ga")
        r.answer()
        #expect(r.shown.contains("issue"))
        r.eisu()
        #expect(r.inserted.joined().contains("issue"))
    }

    /// 文脈の上限（40文字）を超える文でも、文脈はクライアントから読んだものにする
    @Test func reconvertingLongTextUsesGivenContext() {
        var r = Rig()
        r.type(String(repeating: "aiu", count: 15))
        r.key(.enter)
        r.run(r.s.reconvertLast(left: "前の文。"))
        #expect(r.s.context == "前の文。")
    }

    @Test func cancellingReconversionRestoresText() {
        var r = Rig("", ["こうえん": ["公園"]])
        r.run(r.s.reconvert([Word("公園", "こうえん")], left: ""))
        r.keys(.escape, .escape)
        #expect(r.inserted == ["公園"])
        #expect(r.s.isEmpty)
        var l = Rig(park, parkLists)
        l.type("kyouha")
        l.eisu()
        l.run(l.s.reconvertLast())
        l.keys(.escape, .escape)
        #expect(l.inserted == ["今日は", "今日は"])
    }

    @Test func unconvertedKanaIsNotLearned() {
        var r = Rig(park, parkLists)
        r.isSlow = true
        r.type("kyouhakouenn")
        r.key(.enter)
        #expect(r.inserted == ["きょうはこうえん"])
        #expect(r.learned.joined().filter(\.isConverted).isEmpty)
    }
}

@Suite struct Robustness {
    @Test func keysAreKeptInOrderWhileWaiting() {
        var r = Rig(park, parkLists)
        r.others["きょうは"] = []
        r.isSlow = true
        r.type("kyouha")
        r.key(.space)
        #expect(r.s.isWaiting)
        r.type("ko")
        #expect(r.shown == "きょうは")
        r.isSlow = false
        r.answer()
        #expect(!r.s.isWaiting)
        #expect(r.shown == "今日はこ")
        #expect(r.inserted == [])
    }

    @Test func eisuWhileWaitingKeepsQueuedKeys() {
        var r = Rig(park, parkLists)
        r.isSlow = true
        r.type("kyouha")
        r.key(.space)
        r.type("ko")
        r.eisu()
        #expect(r.inserted.joined() == "きょうはこ")
        #expect(r.s.isEmpty)
    }

    @Test func unansweredRequestsAreAskedAgain() {
        var r = Rig(park, parkLists)
        r.isSlow = true
        r.type("kyouha")
        for e in r.pending { r.s.unanswered(e) }
        r.pending = []
        let again = r.s.prepareToCommit()
        #expect(again.effects == [.convert(reading: "きょうは", left: "", isAhead: false)])
        r.run(again.effects)
        r.answer()
        r.eisu()
        #expect(r.inserted == ["今日は"])
    }

    @Test func lateContextReconverts() {
        var r = Rig(park, parkLists)
        r.isSlow = true
        r.type("kyouha")
        r.run(r.s.setContext("昨日は雨。"))
        #expect(r.pending.last == .convert(reading: "きょうは", left: "昨日は雨。", isAhead: false))
        r.answer()
        #expect(r.shown == "今日は")
    }

    /// return がアプリに渡ったら、文が終わったとみなして文脈に「。」を足す
    @Test func typedTextStaysAsContext() {
        var r = Rig(park, parkLists)
        r.type("kyouha")
        r.eisu()
        #expect(r.s.context == "今日は")
        r.key(.space)
        r.key(.shiftSpace)
        #expect(r.s.context == "今日は\u{3000} ")
        r.key(.backspace)
        r.key(.backspace)
        #expect(r.s.context == "今日は")
        let isTaken = [r.key(.enter), r.key(.enter)]
        #expect(isTaken == [false, false])
        #expect(r.s.context == "今日は。")
        r.keys(.backspace, .backspace)
        #expect(r.s.context == "今日は。")
        // 前の文を読めないターミナルでは空が返る
        r.run(r.s.setContext(""))
        #expect(r.s.context == "今日は。")
        r.isSlow = true
        r.type("kyouha")
        #expect(r.pending.last == .convert(reading: "きょうは", left: "今日は。", isAhead: false))
    }

    /// 変換エンジンが1語で返す「という」などは途中で文節が切れるが、文字が失われないこと
    @Test(arguments: [
        ("今日/きょう は テスト/てすと という/という 言葉/ことば の 意味/いみ を 調べ/しらべ まし た", "kyouhatesutotoiukotobanoimiwosirabemasita"),
        ("今日/きょう の 会議/かいぎ について/について 資料/しりょう を 作り/つくり まし た", "kyounokaiginituitesiryouwotukurimasita"),
        ("それ は 問題/もんだい ではない/ではない と 思い/おもい ます", "sorehamondaidehanaitoomoimasu"),
    ]) func clausesCutInsideWords(_ sentence: String, _ keys: String) {
        var r = Rig(sentence)
        var typed = RomajiBuffer()
        let words = sentence.split(separator: " ").map { $0.split(separator: "/") }
        func kana(_ s: String) -> String { words.reduce(s) { $0.replacingOccurrences(of: $1[0], with: $1.last!) } }
        for c in keys {
            r.type(String(c))
            typed.insert(c)
            // ローマ字の途中でも、どのキーでも落ちないこと
            func committed(_ keys: Key...) -> String {
                var x = r
                if keys.isEmpty { x.pause() }
                for k in keys.isEmpty ? [.space] : keys { x.key(k) }
                x.eisu()
                return kana(x.inserted.joined())
            }
            let after = [Key.enter, .left, .escape, .backspace, .space].map { committed($0) }
            let paused = committed()
            guard typed.pending.isEmpty else { continue }
            #expect(Array(after.prefix(3)) == [typed.kana, typed.kana, typed.kana], "\(typed.kana)")
            #expect(after[3] == String(typed.kana.dropLast()), "\(typed.kana)")
            // 台本に無い読みはカタカナになる
            #expect(after[4].hiragana == typed.kana, "\(typed.kana)")
            #expect(paused.hiragana == typed.kana, "\(typed.kana)")
        }
    }

    /// 文脈が変わると、確定時に再変換されて表示と違う文字になる
    @Test func contextStaysWhileTyping() {
        let long = "今日/きょう は いい 天気/てんき な ので 友達/ともだち と 公園/こうえん で 遊ぶ/あそぶ"
        var r = Rig(long, parkLists)
        r.run(r.s.setContext(String(repeating: "前の文。", count: 10)))
        r.type("kyouhaiitennkinanodetomodatitokouenndeasobu")
        #expect(!r.inserted.isEmpty)
        let isReady = r.s.prepareToCommit()
        #expect(isReady.isReady && isReady.effects.isEmpty)
        r.eisu()
        #expect(r.s.context.count == 40)
    }

    /// 「n」だけなら n のまま、「ほn」なら「ほん」にする
    @Test func loneNStaysAsTyped() {
        for ends: (inout Rig) -> Void in [
            { $0.key(.enter) }, { $0.eisu() },
            {
                $0.pause()
                $0.key(.enter)
            },
        ] {
            var r = Rig()
            r.type("n")
            #expect(r.s.preedit.text == "n")
            ends(&r)
            #expect(r.inserted == ["n"])
            #expect(!r.learned.flatMap { $0 }.contains { $0.reading == "ん" })
            var h = Rig()
            h.type("ho")
            h.type("n")
            ends(&h)
            #expect(h.inserted == ["ほん"])
        }
        var nn = Rig()
        nn.type("nn")
        nn.key(.enter)
        #expect(nn.inserted == ["ん"])
    }

    @Test func waitGivesUp() {
        var r = Rig(park, parkLists)
        r.isSlow = true
        r.type("kyouha")
        r.key(.space)
        r.type("ko")
        r.expireWait()
        #expect(!r.s.isWaiting)
        #expect(r.shown == "きょうはこ")
        // 1つ目の応答の後に文全体の変換を待つ場合も、上限が効く
        var q = Rig("今日/きょう は 友達/ともだち と 公園/こうえん に 行く/いく")
        q.type("kyouhatomodatitokouennni")
        q.isSlow = true
        q.type("iku")
        q.key(.space)
        q.type("ka")
        while q.s.isWaiting, !q.pending.isEmpty, case .convert(let reading, _, _, _) = q.pending[0],
            !reading.hasPrefix("きょうは")
        { q.reply(q.pending.removeFirst()) }
        #expect(q.s.isWaiting)
        q.pending = []
        q.expireWait()
        #expect(!q.s.isWaiting)
        #expect(q.s.preedit.text.hasSuffix("か"))
    }

    @Test func staleResultsAreIgnored() {
        var r = Rig(park, parkLists)
        r.isSlow = true
        r.type("kyouha")
        let old = r.pending
        r.key(.escape)
        r.key(.escape)
        r.type("asita")
        old.forEach { r.reply($0) }
        #expect(r.shown == "あした")
        r.run(
            r.s.converted(
                Conversion(reading: "あした", candidates: [Candidate(words: [Word("明日", "あした")], score: 0)], stats: nil),
                left: "ちがう"))
        #expect(r.shown == "あした")
    }

    @Test func mismatchedReadingFallsBackToKana() {
        var r = Rig()
        r.isSlow = true
        r.type("asita")
        r.run(
            r.s.converted(
                Conversion(reading: "あした", candidates: [Candidate(words: [Word("今日", "きょう")], score: 0)], stats: nil),
                left: ""))
        #expect(r.shown == "あした")
    }

    /// 変換の遅延、順番の入れ替わり、応答なしのどれでも、入力した文字が失われないこと
    @Test func typedKanaIsNeverLost() {
        let syllables = "a i u e o ka ki ku shi sya tta kkyo nn n' ha wo ni mu ryo - , . ga ji tu".split(separator: " ")
            .map(String.init)
        let moves: [Key] = [
            .space, .space, .shiftSpace, .enter, .tab, .left, .right, .up, .down, .shiftLeft, .shiftRight, .home, .end,
            .pageDown, .script(.katakana), .script(.hiragana),
        ]
        var seed: UInt64 = 11
        func next(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % n
        }
        for round in 0..<600 {
            // カタカナにするだけの変換なら、ひらがなに戻して入力と比べられる
            var r = Rig()
            r.isKatakana = true
            r.isSlow = round % 4 != 0
            r.english = ["issue": "issue", "google": "Google"]
            let hasEnglish = round % 3 == 0
            var typed = RomajiBuffer()
            var out = ""
            func check(_ what: String) {
                let now = (r.text + r.s.preedit.text).filter { $0 != "\u{3000}" && $0 != " " }
                    .lowercased().replacingOccurrences(of: "google", with: "ごおgぇ").replacingOccurrences(
                        of: "issue", with: "いっすえ"
                    ).typedBack
                if now != out + typed.kana + typed.pending {
                    Issue.record("\(round): \(what)\n  打った字 \(out + typed.kana + typed.pending)\n  いまの字 \(now)")
                }
            }
            for _ in 0..<50 {
                switch next(14) {
                case 0...6:
                    let t =
                        hasEnglish && typed.pending.isEmpty && next(5) == 0
                        ? ["issue", "google"][next(2)] : syllables[next(syllables.count)]
                    r.type(t)
                    t.forEach { typed.insert($0) }
                case 7...9:
                    // 未完成の子音は「ん」に変わることがあるため、母音を足してから操作する
                    if !typed.pending.isEmpty {
                        r.type("a")
                        typed.insert("a")
                    }
                    r.key(moves[next(moves.count)])
                case 10: r.pause()
                case 11: r.shuffleAndDrop(next)
                case 12: r.expireWait()
                default:
                    if !typed.pending.isEmpty {
                        r.type("a")
                        typed.insert("a")
                    }
                    // 再変換は、直前に確定した文の直後にカーソルがある場合だけ（実際の動作と同じ）
                    if next(3) == 0 {
                        r.eisu()
                    } else if next(3) == 0, let t = r.s.lastText, r.text.hasSuffix(t) {
                        r.run(r.s.reconvertLast())
                    }
                }
                // 待機中のキー入力は表示に反映されないため、待機が終わってから比べる
                if !r.s.isWaiting { check("途中") }
            }
            if !typed.pending.isEmpty {
                r.type("a")
                typed.insert("a")
            }
            r.eisu()
            check("最後")
            #expect(r.s.isEmpty)
            out = ""
        }
    }

    @Test func randomKeysNeverBreak() {
        var seed: UInt64 = 7
        func next(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % n
        }
        let others: [Key] = [
            .space, .shiftSpace, .enter, .tab, .escape, .backspace, .delete, .left, .right, .up, .down, .shiftLeft,
            .shiftRight, .pageUp, .pageDown, .home, .end, .script(.katakana), .script(.roman), .script(.hiragana),
            .shiftTap, .option("[", shift: false), .keypad("1"),
        ]
        for _ in 0..<300 {
            var r = Rig(park, parkLists)
            r.isSlow = next(3) == 0
            for _ in 0..<60 {
                switch next(12) {
                case 0...6:
                    r.type(
                        String("aiueokstnhmyrwgAG1.,"[String.Index(utf16Offset: next(20), in: "aiueokstnhmyrwgAG1.,")]))
                case 7...8: r.key(others[next(others.count)])
                case 9: r.pause()
                case 10:
                    r.answer()
                    if next(4) == 0 { r.expireWait() }
                default: if next(6) == 0 { r.eisu() } else if next(6) == 0 { r.run(r.s.reconvertLast()) }
                }
                let p = r.s.preedit
                let n = p.text.utf16.count
                #expect(p.selection.lowerBound >= 0 && p.selection.upperBound <= n)
                if let u = r.s.popup { #expect(!u.rows.isEmpty && u.offset <= n && (u.selected ?? 0) < u.rows.count) }
                #expect(r.s.isEmpty == p.text.isEmpty)
            }
        }
    }
}
