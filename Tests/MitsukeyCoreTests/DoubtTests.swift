import Testing

@testable import MitsukeyCore

private func words(_ s: String) -> [Word] { Rig.words(s) }
private func candidate(_ s: String) -> Candidate { Candidate(words: words(s), score: 0) }

/// スペースで選ぶ不確かな箇所（Apple は先頭の文節を選ぶだけ）
@Suite struct DoubtTests {
    private let shown = [words("今日/きょう は"), words("講演/こうえん に"), words("行く/いく")]

    @Test func findsTheFirstDifference() {
        let d = Doubt.find(
            shown,
            in: [
                candidate("今日/きょう は 講演/こうえん に 行く/いく"), candidate("今日/きょう は 公園/こうえん に 行く/いく"),
                candidate("京/きょう は 講演/こうえん に 行く/いく"),
            ])
        #expect(d?.range == 1..<2)
        #expect(d?.ideas.first?.surface == "公園に")
        #expect(Doubt.find(shown, in: [candidate("今日/きょう は 講演/こうえん に 行く/いく")]) == nil)
        #expect(Doubt.find(shown, in: []) == nil)
    }

    /// 語の区切りが違う候補では、両方に共通の区切りまで範囲を広げる
    @Test func widensToSharedBoundaries() {
        let d = Doubt.find([words("会議/かいぎ 傘/さん"), words("に")], in: [candidate("会議/かいぎ さん に")])
        #expect(d?.range == 0..<1)
        #expect(d?.ideas.first?.surface == "会議さん")
        let two = Doubt.find(
            [words("今日/きょう は"), words("着物/きもの を"), words("着/き ます")], in: [candidate("今日/きょう 履物/はきもの を 着/き ます")])
        #expect(two?.range == 0..<2)
        #expect(two?.ideas.first?.surface == "今日履物を")
    }

    /// 記号の幅だけの違いは対象外
    @Test func ignoresSigns() {
        #expect(Doubt.find([words("会議/かいぎ"), words("。")], in: [candidate("会議/かいぎ ．/。")]) == nil)
        #expect(
            Doubt.find([words("会議/かいぎ"), words("。")], in: [candidate("会議/かいぎ ．/。"), candidate("懐疑/かいぎ 。")])?.range
                == 0..<1)
    }
}

@Suite struct SpaceChangesTheDoubtfulClause {
    private func rig(_ others: String...) -> Rig {
        var r = Rig(
            "今日/きょう は 講演/こうえん に 行く/いく", ["こうえんに": ["講演に", "公演に", "公園に"], "きょうは": ["今日は", "京は"], "いく": ["行く", "逝く"]])
        r.others["きょうはこうえんにいく"] = others.map(Rig.words)
        r.type("kyouhakouennniiku")
        return r
    }

    @Test func oneSpaceFixesIt() {
        var r = rig("今日/きょう は 公園/こうえん に 行く/いく")
        r.key(.space)
        #expect(r.shown == "今日は|[公園に]|行く")
        #expect(r.visible == ["講演に", "*公園に", "公演に", "コウエンニ"])
        var done = r
        done.eisu()
        #expect(done.inserted == ["今日は公園に行く"])
        #expect(done.learned.last?.first { $0.surface == "公園" }?.isChosen == true)
        // 続けて押すと同じ文節の次の候補、⇧スペースと ↑ は変更前の表記
        var on = r
        on.key(.space)
        #expect(on.shown == "今日は|[公演に]|行く")
        on = r
        on.key(.shiftSpace)
        #expect(on.shown == "今日は|[講演に]|行く")
        on = r
        on.key(.up)
        #expect(on.shown == "今日は|[講演に]|行く")
        // → は変更を保ち、esc は変更前の文に戻す
        on = r
        on.key(.right)
        #expect(on.shown == "今日は公園に|[行く]")
        on = r
        on.key(.escape)
        #expect(on.shown == "今日は講演に行く")
        r.type("n")
        #expect(r.s.preedit.text == "今日は公園に行くn")
    }

    @Test func changesBeforeTheListArrives() {
        var r = rig("今日/きょう は 公園/こうえん に 行く/いく")
        r.isSlow = true
        r.key(.space)
        #expect(r.shown == "今日は|[公園に]|行く")
        #expect(r.s.popup == nil)
        var done = r
        done.eisu()
        #expect(done.inserted == ["今日は公園に行く"])
        r.answer()
        #expect(r.visible.contains("*公園に"))
    }

    /// 見込みが低くかなで表示していた語が、esc の直後の確定で漢字にならないこと
    @Test func escapeThenCommitKeepsWhatWasSeen() {
        var r = Rig("今日/きょう は 会議/かいぎ", ["かいぎ": ["会議", "懐疑"]])
        r.probability = 0
        r.type("kyouhakaigi")
        r.pause()
        #expect(r.shown == "きょうはかいぎ")
        for k in [Key.space, .left, .right, .down] {
            var x = r
            x.keys(k, .escape)
            #expect(x.shown == "きょうはかいぎ", "\(k)")
            x.eisu()
            #expect(x.inserted == ["きょうはかいぎ"], "\(k)")
        }
    }

    /// 待機中に先頭の文節が確定した場合、esc で戻して文字が二重にならないこと
    @Test func escapeAfterACommitWhileWaiting() {
        var r = Rig("今日/きょう は 公園/こうえん に 友達/ともだち と 散歩/さんぽ に 行く/いく")
        r.type("kyouhakouennnitomodatitosanponiik")
        r.isSlow = true
        r.type("u")
        r.key(.space)
        r.answer()
        r.isSlow = false
        r.key(.escape)
        r.eisu()
        #expect(r.inserted == ["今日は", "こうえんにともだちとさんぽにいく"])
        #expect(r.text == "今日はこうえんにともだちとさんぽにいく")
        #expect(r.learned.map { $0.map(\.surface).joined() } == [r.text])
    }

    /// カタカナで確定したことが無い語は、ほかの候補より英語のつづりを先に出す
    @Test func katakanaBecomesEnglish() {
        func rig(_ idea: String, _ hints: [Candidate] = [], gap: Double = 0) -> Rig {
            var r = Rig("コミット/こみっと し て", ["こみっと": ["commit", "Commit", "コミット"], "こみっとして": ["commitして", "Commitして"]])
            r.others["こみっとして"] = [Rig.words(idea)]
            r.hints["こみっとして"] = hints
            r.gap = gap
            r.type("komittosite")
            r.key(.space)
            return r
        }
        for idea in ["こみっと/こみっと し て", "Commit/こみっと し て"] {
            var r = rig(idea, [Rig.hint(.english, "commit/こみっと し て")])
            #expect(r.s.preedit.text == "commitして", "\(idea)")
            r.eisu()
            #expect(r.inserted == ["commitして"], "\(idea)")
        }
        #expect(rig("こみっと/こみっと し て").s.preedit.text == "こみっとして")
        #expect(rig("Commit/こみっと し て").s.preedit.text == "Commitして")
        // 点差の大きい、ひらがなにするだけの候補は使わず、一覧の先頭の候補を出す
        #expect(rig("こみっと/こみっと し て", gap: 6).s.preedit.text == "commitして")
    }

    /// 変換済みの文節にかなの語（うまく）があっても、その前まで探す
    @Test func looksPastKanaWords() {
        let sentence = "講演/こうえん で うまく 話せる/はなせる ように 練習/れんしゅう する"
        let reading = "こうえんでうまくはなせるようにれんしゅうする"
        func typed() -> Rig {
            var r = Rig(sentence, ["こうえんで": ["講演で", "公園で"]])
            r.others[reading] = [Rig.words("公園/こうえん で うまく 話せる/はなせる ように 練習/れんしゅう する")]
            return r
        }
        var r = typed()
        r.type("kouenndeumakuhanaseruyounirennsyuusuru")
        r.key(.space)
        #expect(r.text.isEmpty)
        #expect(r.shown == "[公園で]|うまく話せるように練習する")
        // ユーザーがかなやカタカナに変えた部分は変えない
        for key in [Key.escape, .script(.katakana)] {
            var k = typed()
            k.type("kouennde")
            k.key(key)
            let kept = k.s.preedit.text
            k.type("umakuhanaseruyouni")
            k.key(.space)
            #expect((k.text + k.s.preedit.text).hasPrefix(kept), "\(k.shown)")
        }
    }

    /// 別の候補が無ければ先頭の文節を選ぶだけで、1文節なら次の候補に変える
    @Test func withoutAnotherIdea() {
        var r = rig()
        r.key(.space)
        #expect(r.shown == "[今日は]|講演に行く")
        var one = Rig("了解/りょうかい です", ["りょうかいです": ["了解です", "領海です"]])
        one.type("ryoukaidesu")
        one.key(.space)
        #expect(one.shown == "[領海です]")
    }

    @Test func revealsWhatWasHidden() {
        var r = Rig("今日/きょう は 会議/かいぎ", ["かいぎ": ["会議", "懐疑"]])
        r.probability = 0
        r.type("kyouhakaigi")
        #expect(r.shown == "きょうはかいぎ")
        r.key(.space)
        #expect(r.shown == "今日は|[会議]")
        var one = Rig("会議/かいぎ", ["かいぎ": ["会議", "懐疑"]])
        one.probability = 0
        one.type("kaigi")
        one.key(.space)
        #expect(one.shown == "[会議]")
    }
}

/// サジェストウィンドウには、1回目のスペースで変わる箇所の候補を出す
@Suite struct WindowShowsTheDoubtfulClause {
    private let lists = [
        "こうえんに": ["公園に", "公演に", "講演に"], "きょうは": ["今日は", "京は"], "いく": ["行く", "逝く"], "かいぎに": ["会議に", "懐疑に"],
        "こみっとを": ["コミットを", "commitを", "Commitを"],
    ]
    private func rig(
        _ sentence: String, _ others: String..., gap: Double = 0, hints: [Candidate] = [], isHalfTyped: Bool = false
    ) -> Rig {
        var r = Rig(sentence, lists)
        var typed = RomajiBuffer(spelling: Rig.words(sentence).reading)
        typed.flush()
        r.others[typed.kana] = others.map(Rig.words)
        r.hints[typed.kana] = hints
        r.gap = gap
        r.isHalfTyped = isHalfTyped
        if isHalfTyped { r.s.judge.showsAll = true }
        r.type(typed.typed)
        return r
    }
    private func paused(_ r: Rig) -> Rig {
        var r = r
        r.pause()
        return r
    }

    /// サジェストウィンドウの表示前と表示後で、スペースの結果が同じになること
    @Test func spaceTakesTheFirstRow() {
        let all = [
            rig(park, "今日/きょう は 公演/こうえん に 行く/いく", "京/きょう は 公園/こうえん に 行く/いく"),
            rig(park, "京/きょう は 公園/こうえん に 行く/いく"), rig(park, "今日/きょう は 公園/こうえん に 逝く/いく"),
            rig("今日/きょう は 会議/かいぎ に 出/で ます 。", "今日/きょう は 懐疑/かいぎ に 出/で ます 。"),
            rig("コミット/こみっと を 見る/みる", "こみっと を 見る/みる"),
            rig("コミット/こみっと を 見る/みる", gap: 9, hints: [Rig.hint(.english, "commit/こみっと を 見る/みる")]),
            rig("今日/きょう は 夜露/よろ", "今日/きょう は 丁/よろ", hints: [Rig.hint(.registered, "今日/きょう は よろしくお願いします/よろ")]),
        ]
        for r in all {
            var quick = r
            var slow = paused(r)
            #expect(slow.rows.count > 0, "\(r)")
            let first = slow.rows.first
            quick.key(.space)
            slow.key(.space)
            #expect(slow.shown == quick.shown, "\(quick.shown) \(slow.shown)")
            #expect(slow.shown.contains("["), "\(quick.shown) \(slow.shown)")
            #expect(slow.chosen == first, "\(quick.shown) \(slow.shown)")
            // 2回目以降も同じ順番
            for _ in 0..<2 {
                quick.key(.space)
                slow.key(.space)
                #expect(slow.shown == quick.shown, "\(quick.shown) \(slow.shown)")
            }
        }
    }

    /// 点差が大きければサジェストウィンドウを出さないが、スペースでは同じ箇所を変える
    @Test func confidentConversionStaysQuiet() {
        #expect(paused(rig(park, "今日/きょう は 公演/こうえん に 行く/いく", gap: Doubt.suggestionGap)).rows == ["公演に", "講演に"])
        var r = paused(rig(park, "今日/きょう は 公演/こうえん に 行く/いく", gap: Doubt.suggestionGap + 0.1))
        #expect(r.s.popup == nil)
        r.key(.space)
        #expect(r.shown == "今日は|[公演に]|行く")
        #expect(paused(rig(park)).s.popup == nil)
    }

    /// 変換済みのかなの文節とその前も対象にし、ユーザーが選んだ文節やかなに戻した文節は除く
    @Test func looksThroughSettledKana() {
        var r = Rig("上手/うま く 伝/つた え られ ない けど 本当/ほんとう に ありがとう", [:])
        r.sentence = Rig.words("うまく 伝/つた え られ ない けど 本当/ほんとう に")
        r.others["うまくつたえられないけどほんとうに"] = [Rig.words("上手/うま く 伝/つた え られ ない けど 本当/ほんとう に")]
        r.type("umakututaerarenaikedohonntouni")
        r.pause()
        #expect(r.rows == ["上手く"])
        #expect(r.s.popup?.offset == 0)
        r.key(.space)
        #expect(r.shown.hasPrefix("[上手く]"))
        #expect(r.s.preedit.text == "上手く伝えられないけど本当に")
        for undo: [Key] in [[.escape], [.script(.hiragana)], [.left, .space, .enter]] {
            var k = Rig("今日/きょう は 会議/かいぎ に", lists)
            k.type("kyouha")
            undo.forEach { k.key($0) }
            let kept = k.s.preedit.text
            k.others["きょうはかいぎに"] = [Rig.words("京/きょう は 会議/かいぎ に")]
            k.type("kaigini")
            k.pause()
            #expect(k.rows == ["懐疑に"], "\(kept)")
            k.key(.space)
            #expect(k.s.preedit.text == kept + "懐疑に", "\(undo)")
        }
    }

    /// ↑ で隠れていた行に戻ると、その分だけ高くなる
    @Test func windowIsAsTallAsItsRows() {
        let two = paused(rig("今日/きょう は 会議/かいぎ に", "今日/きょう は 懐疑/かいぎ に", "今日/きょう は 会議/かいぎ 二/に"))
        #expect(two.rows.count == two.s.popup?.drawnRows)
        #expect(two.rows.count < 5)
        var r = Rig("期間/きかん", ["きかん": ["期間", "機関"]])
        r.type("kikann")
        r.key(.space)
        #expect(r.visible == ["期間", "*機関", "キカン"])
        #expect(r.s.popup?.drawnRows == 3)
        r.key(.up)
        r.key(.up)
        #expect(r.visible == ["キカン", "*きかん", "期間", "機関", "キカン"])
        #expect(r.s.popup?.drawnRows == 5)
        // 番号つきの一覧も、9行より少なければその分だけ低くする
        var few = r.s.popup!
        few.isFull = true
        #expect(few.drawnRows == min(9, few.rows.count - few.top))
    }

    /// 入力途中の語の候補は出さないが、1語だけで漢字を隠している場合は出す
    @Test func halfTypedWordStaysQuiet() {
        #expect(paused(rig("今日/きょう は 会議/かいぎ に", "今日/きょう は 懐疑/かいぎ に", isHalfTyped: true)).s.popup == nil)
        #expect(paused(rig("会議/かいぎ に", "懐疑/かいぎ に", isHalfTyped: true)).s.popup == nil)
        var hidden = Rig("橋/はし", ["はし": ["橋", "端"]])
        hidden.isHalfTyped = true
        hidden.probability = 0.1
        hidden.type("hasi")
        hidden.pause()
        #expect(hidden.shown == "はし")
        #expect(hidden.rows == ["橋", "端"])
        // 前の文節が不確かなら、その候補は出す
        #expect(paused(rig("今日/きょう は 会議/かいぎ に", "京/きょう は 会議/かいぎ に", isHalfTyped: true)).rows == ["京は"])
    }

    /// カタカナで確定したことのある語のつづりは、サジェストウィンドウに出さず、スペースで使う
    @Test func knownSpellingsWaitForSpace() {
        let known = [Rig.hint(.spelling, "commit/こみっと し て")]
        var r = paused(rig("コミット/こみっと し て", "コミット/こみっと し 手/て", gap: 9, hints: known))
        #expect(r.s.popup == nil)
        r.key(.space)
        #expect(r.s.preedit.text == "commitして")
        r = paused(rig("コミット/こみっと し て", "コミット/こみっと し 手/て", hints: known))
        r.key(.space)
        #expect(r.s.preedit.text == "コミットし手")
    }

    /// 連続した記号の絵文字はサジェストウィンドウに出さず、不確かな箇所が無ければスペースで使う
    @Test func repeatedMarksBecomeEmoji() {
        let marks = [Rig.hint(.marks, "凄い/すごい ❗❗/！！")]
        var r = paused(rig("凄い/すごい ！！", "すごい ！！", gap: 3, hints: marks))
        #expect(r.s.popup == nil)
        r.key(.space)
        #expect(r.s.preedit.text == "凄い❗❗")
        r = paused(rig("凄い/すごい ！！", "すごい ！！", gap: 1, hints: marks))
        r.key(.space)
        #expect(r.s.preedit.text == "すごい！！")
        // カタカナにするかどうかだけの違いは、不確かな箇所とみなさない
        r = paused(rig("すごい/すごい ！！", "スゴイ/すごい ！！", gap: 1, hints: [Rig.hint(.marks, "すごい ❗❗/！！")]))
        #expect(r.s.popup == nil)
        r.key(.space)
        #expect(r.s.preedit.text == "すごい❗❗")
    }

    /// 英語のつづりは、後ろの2文節なら点差に関係なく出す（不確かな箇所がほかにあれば、そちらが先）
    @Test func englishComesAfterTheDoubt() {
        let commit = [Rig.hint(.english, "commit/こみっと を 見る/みる"), Rig.hint(.english, "Commit/こみっと を 見る/みる")]
        #expect(paused(rig("コミット/こみっと を 見る/みる", hints: commit)).rows == ["commitを", "Commitを"])
        #expect(paused(rig("コミット/こみっと を 見る/みる", "コミット/こみっと を 観る/みる", hints: commit)).rows == ["観る"])
        #expect(
            paused(rig("コミット/こみっと を 見る/みる", "コミット/こみっと を 観る/みる", gap: 9, hints: commit)).rows == ["commitを", "Commitを"])
        let far = [Rig.hint(.english, "commit/こみっと を 明日/あした 見る/みる")]
        #expect(paused(rig("コミット/こみっと を 明日/あした 見る/みる", hints: far)).s.popup == nil)
        // その語自体が不確かなら、つづりを先頭に出す
        #expect(
            paused(rig("コミット/こみっと を 見る/みる", "こみっと を 見る/みる", hints: commit)).rows == ["commitを", "Commitを", "こみっとを"])
    }

    @Test func symbolsFollowTheWords() {
        let r = paused(rig("異常/いじょう", "以上/いじょう", hints: [Rig.hint(.symbol, "≧/いじょう")]))
        #expect(r.rows == ["以上", "≧"])
        #expect(paused(rig("矢印/やじるし", "矢じるし/やじるし", gap: 9, hints: [Rig.hint(.symbol, "→/やじるし")])).rows == ["→"])
    }

    /// 予測は開始位置が同じ場合だけ混ぜ、不確かな箇所が無ければ予測だけを出す
    @Test func predictionsMixOnlyFromTheSamePlace() {
        func rows(_ sentence: String, _ other: String, gap: Double = 0) -> [String] {
            var r = rig(sentence, other, gap: gap)
            r.s.phrases.add(
                Rig.words("会議/かいぎ に 出る/でる 予定/よてい です").map { Learned($0.surface, $0.reading, isChosen: false) })
            r.pause()
            return r.rows
        }
        #expect(rows("会議/かいぎ に", "懐疑/かいぎ に") == ["懐疑に", "会議に出る", "会議に出る予定です"])
        #expect(rows("今日/きょう は 、 会議/かいぎ に", "京/きょう は 、 会議/かいぎ に") == ["京は"])
        #expect(rows("今日/きょう は 、 会議/かいぎ に", "京/きょう は 、 会議/かいぎ に", gap: 9) == ["会議に出る", "会議に出る予定です"])
    }

    /// 依頼は文全体の変換と不確かな箇所の候補の1回ずつで、続きを入力したらやめる
    @Test func asksForLittle() {
        var r = rig("今日/きょう は 公園/こうえん に 行き/いき ます", "今日/きょう は 公演/こうえん に 行き/いき ます")
        r.isSlow = true
        r.pause()
        func asks() -> [Effect] {
            r.pending.filter {
                switch $0 {
                case .correct, .predict: false
                default: true
                }
            }
        }
        #expect(asks() == [.convert(reading: "きょうはこうえんにいきます", left: "", isAhead: true)])
        var typed = r
        typed.type("t")
        typed.answer()
        #expect(typed.s.popup == nil)
        #expect(typed.pending.isEmpty)
        let first = asks()[0]
        r.pending = []
        r.reply(first)
        #expect(asks() == [.list(reading: "こうえんに", left: "今日は")])
        #expect(r.s.popup == nil)
        r.answer()
        #expect(r.rows == ["公演に", "講演に"])
        // 不確かな箇所が無ければ、候補も依頼しない
        var quiet = rig(park)
        quiet.isSlow = true
        quiet.pause()
        quiet.answer()
        #expect(quiet.s.popup == nil)
        #expect(quiet.pending.isEmpty)
    }

    /// サジェストウィンドウの表示後に、遅れた変換で前の文節が分かれても、文字が失われないこと
    @Test func lateReplySplitsAnEarlierClause() {
        var r = Rig("公園/こうえん の 店/みせ で 会議/かいぎ に", lists)
        r.others["かいぎに"] = [Rig.words("懐疑/かいぎ に")]
        r.others["こうえんのみせでかいぎに"] = [Rig.words("公園/こうえん の 店/みせ で 懐疑/かいぎ に")]
        r.isSlow = true
        r.type("kouennnomisede")
        r.key(.down)
        r.expireWait()
        let late = r.pending
        r.pending = []
        r.isSlow = false
        r.type("kaigini")
        r.pause()
        #expect(r.rows == ["懐疑に"])
        #expect(r.shown == "こうえんのみせで会議に")
        late.forEach { r.reply($0) }
        r.key(.space)
        #expect(r.s.preedit.text == "公園の店で懐疑に")
    }

    /// サジェストウィンドウの表示中も表示どおりに確定し、選んだ後は選んだ候補で確定する
    @Test func committingKeepsWhatIsSeen() {
        var r = paused(rig(park, "今日/きょう は 公演/こうえん に 行く/いく"))
        var done = r
        done.eisu()
        #expect(done.inserted == ["今日は公園に行く"])
        r.key(.space)
        done = r
        done.eisu()
        #expect(done.inserted == ["今日は公演に行く"])
        #expect(done.learned.last?.filter(\.isChosen).map(\.surface) == ["公演", "に"])
        // esc で選択前の文に戻し、サジェストウィンドウは再表示しない
        r.key(.escape)
        #expect(r.shown == "今日は公園に行く")
        r.pause()
        #expect(r.s.popup == nil)
    }
}
