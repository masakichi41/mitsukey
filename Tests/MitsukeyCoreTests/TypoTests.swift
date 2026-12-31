import Testing

@testable import MitsukeyCore

@Suite struct TypoFixes {
    /// キー入力の1か所を直して全体を読み直す、遅いが確実な実装（比較用）
    private func naive(_ typed: String) -> Set<String> {
        let k = Array(typed)
        let original = Typo.reading(of: typed)
        var out = Set<String>()
        func add(_ s: [Character]) {
            let r = Typo.reading(of: String(s))
            if r != original, !r.contains(where: { $0.isASCII && $0.isLetter }) { out.insert(r) }
        }
        func isKey(_ c: Character) -> Bool { c.isLetter || c == "-" }
        for i in k.indices where isKey(k[i]) {
            add(Array(k[..<i] + k[(i + 1)...]))
            if i + 1 < k.count, k[i + 1] != k[i], isKey(k[i + 1]) {
                add(Array(k[..<i]) + [k[i + 1], k[i]] + Array(k[(i + 2)...]))
            }
            for c in Typo.neighbors[k[i]] ?? [] { add(Array(k[..<i]) + [c] + Array(k[(i + 1)...])) }
        }
        for i in 0...k.count { for c in "abcdefghijklmnopqrstuvwxyz-" { add(Array(k[..<i]) + [c] + Array(k[i...])) } }
        return out
    }

    /// 前後のかなだけを読み直す実装が、全体を読み直す実装と同じ候補を出すこと
    @Test func sameAsRereadingAllKeys() {
        let samples = [
            "konnitiha", "minnadetabe", "ryoukaisimasta", "nokosraeteiru", "wokonyna", "nikwnnsuru", "a-monndo",
            "tui-tosimasu", "gakouniitte", "kyouhs", "xtu", "nn", "a", "12gatu",
            "asitanokaignosiryou", "bsugateiryuuzyoni", "zibunnnokajngaewo",
        ]
        for typed in samples {
            let fixes = Typo.fixes(of: typed)
            let original = Array(Typo.reading(of: typed))
            #expect(Set(fixes.map(\.reading)) == naive(typed), "\(typed)")
            #expect(Set(fixes.map(\.reading)).count == fixes.count, "\(typed)")
            for f in fixes {
                #expect(Typo.reading(of: f.keys) == f.reading, "\(typed) → \(f.keys)")
                let r = Array(f.reading)
                #expect(r.prefix(f.head) == original.prefix(f.head), "\(f)")
                #expect(r.suffix(f.tail) == original.suffix(f.tail), "\(f)")
                #expect(f.head + f.tail <= min(r.count, original.count), "\(f)")
            }
        }
    }

    @Test func coversCommonMistakes() {
        func fixed(_ typed: String) -> Set<String> { Set(Typo.fixes(of: typed).map(\.reading)) }
        #expect(fixed("konnitiha").contains("こんにちは"))  // n の不足
        #expect(fixed("minnnnade").contains("みんなで"))  // n の余分
        #expect(fixed("gakouni").contains("がっこうに"))  // 子音の重ね忘れ
        #expect(fixed("ryoukaisimasta").contains("りょうかいしました"))  // 1文字の不足
        #expect(fixed("otukaresamaresu").contains("おつかれさまです"))  // 隣のキー
        #expect(fixed("asitanokaigionsiryou").contains("あしたのかいぎのしりょう"))  // 前後の入れ替わり
        #expect(fixed("arigatoiu").contains("ありがとう"))  // 1文字の余分
        // 英字が残る入力ミス（Apple も訂正の候補を出す）
        #expect(fixed("asitanokaignosiryou").contains("あしたのかいぎのしりょう"))
        #expect(fixed("bsugateiryuuzyoni").contains("ばすがていりゅうじょに"))
        #expect(fixed("zibunnnokajngaewo").contains("じぶんのかんがえを"))
        // 大文字で始めた英字は訂正しない
        #expect(Typo.fixes(of: "GitHub").isEmpty)
    }

    /// 行は最後の2文節から始め、訂正箇所より後ろからは始めない
    @Test func rowStartsWithTheLastTwoClauses() {
        let fix = Rig.fix("kyouhakouenniiku", "kyouhakouennniiku", Rig.words("今日/きょう は 公園/こうえん に 行く/いく"))
        func row(_ clauses: [String]) -> String? {
            Typo.row(fix, clauses: clauses.map(Rig.words)).map { "\($0.start) \($0.row.text)" }
        }
        #expect(fix.head == 8)
        #expect(row(["今日/きょう は", "公園/こうえん 良/い い", "区/く"]) == "4 公園に行く")
        #expect(row(["今日/きょう は", "公園/こうえん", "良/い い", "区/く"]) == "8 に行く")
        #expect(row(["今日/きょう", "は公園/はこうえん", "良い区/いいく"]) == "3 は公園に行く")
        // 最後の2文節の先頭が訂正後の語の区切りと合わなければ、合う位置か先頭から始める
        #expect(row(["今日は公/きょうはこう", "園/えん", "良い区/いいく"]) == "8 に行く")
        #expect(row(["今日は公/きょうはこう", "園良い区/えんいいく"]) == "0 今日は公園に行く")
        // 最後の2文節が、訂正箇所より後ろから始まる場合
        #expect(row(["今日/きょう は", "公園/こうえん 良/い", "い", "区/く"]) == "4 公園に行く")
        #expect(row([]) == "0 今日は公園に行く")
        #expect(Typo.keys(fix, from: 4, fullWidthDigits: false).typed == "kouennniiku")
        // 変換エンジンの返した読みが食い違う場合は出さない
        var odd = fix
        odd.words[0].reading = "きょ"
        #expect(Typo.row(odd, clauses: []) == nil)
    }
}

/// 訂正の候補は Apple と同じく、停止時にサジェストウィンドウの先頭に出す
@Suite struct Correcting {
    /// 「今日は公園に行く」の n が1つ足りない入力（そのままの読みでも変換できる）
    private let mistyped = "今日/きょう は 公園/こうえん 良/い い 区/く"
    private let lists = ["こうえんいいく": ["公演良い区", "講演いい句"]]
    private let typed = "kyouhakouenniiku", fixed = (keys: "kyouhakouennniiku", words: "今日/きょう は 公園/こうえん に 行く/いく")

    /// 入力し終えて停止した状態（入力中に文節が確定しないよう、見込みを下げておく）
    private func stopped(isSlow: Bool = false, _ ideas: String...) -> Rig {
        var r = Rig(mistyped, lists)
        r.probability = 0.5
        r.others["きょうはこうえんいいく"] = ideas.map(Rig.words)
        r.fixes[typed] = fixed
        r.type(typed)
        #expect(r.shown == "きょうはこうえんいいく")
        #expect(r.s.popup == nil)
        #expect(r.offered.isEmpty)
        r.isSlow = isSlow
        r.pause()
        return r
    }

    @Test func asksOnlyWhenTypingStops() {
        var r = Rig(mistyped, lists)
        r.isSlow = true
        r.type(typed)
        #expect(!r.pending.contains { if case .correct = $0 { true } else { false } })
        r.answer()
        r.pause()
        #expect(
            r.pending.filter { if case .correct = $0 { true } else { false } } == [
                .correct(keys: "kouenniiku", left: "今日は")
            ])
    }

    @Test func fixIsOfferedFirst() {
        let r = stopped()
        #expect(r.rows == ["公園に行くⓘ", "公演良い区", "講演いい句"])
        #expect(r.marks == [.corrected, .none, .none])
        #expect(r.s.popup?.offset == 3)
        #expect(r.s.popup?.selected == nil)
        #expect(r.shown == "今日は公園良い区")
    }

    /// 不確かな箇所の候補は訂正の応答を待たずに出し、訂正が届いたら差し替える
    @Test func ideasDoNotWait() {
        var r = stopped(isSlow: true, "今日/きょう は 講演/こうえん 良/い い 区/く")
        let fix = r.pending.filter { if case .correct = $0 { true } else { false } }
        r.pending.removeAll(where: fix.contains)
        r.answer()
        #expect(r.rows == ["講演良い"])
        #expect(r.s.popup?.offset == 3)
        var lost = r
        fix.forEach { lost.s.unanswered($0) }
        #expect(lost.rows == ["講演良い"])
        fix.forEach { r.reply($0) }
        #expect(r.rows == ["公園に行くⓘ"])
        r.answer()
        #expect(r.rows == ["公園に行くⓘ", "公演良い区", "講演いい句"])
        #expect(r.s.popup?.offset == 3)
    }

    /// 訂正だけが先に届いた場合も、行の開始位置は変わらない
    @Test func fixMayArriveFirst() {
        var r = stopped(isSlow: true)
        let fix = r.pending.filter { if case .correct = $0 { true } else { false } }
        fix.forEach { r.reply($0) }
        #expect(r.rows == ["公園に行くⓘ"])
        #expect(r.s.popup?.offset == 3)
        r.pending.removeAll(where: fix.contains)
        r.answer()
        #expect(r.rows == ["公園に行くⓘ", "公演良い区", "講演いい句"])
        #expect(r.s.popup?.offset == 3)
    }

    /// 停止直前に依頼し、先頭の文節が後から決まった場合は残りのキー入力で依頼し直す
    @Test func earlyFixIsThereFromTheStart() {
        for isLate in [false, true] {
            var r = Rig(mistyped, lists)
            r.probability = 0.5
            r.fixes[typed] = fixed
            r.others["きょうはこうえんいいく"] = [Rig.words("今日/きょう は 講演/こうえん 良/い い 区/く")]
            r.fixes["kouenniiku"] = ("kouennniiku", "公園/こうえん に 行く/いく")
            r.isSlow = isLate
            r.type(typed)
            r.isSlow = true
            let slow = r.pending
            r.pending = []
            func fire(_ k: MitsukeyCore.Timer) { r.run(r.s.fired(k, token: r.timers.last { $0.0 == k }!.1)) }
            fire(.lull)
            let fix = r.pending.filter { if case .correct = $0 { true } else { false } }
            #expect(fix.count == 1, "\(isLate)")
            fix.forEach { r.reply($0) }
            #expect(r.s.popup == nil, "\(isLate)")
            r.pending = []
            fire(.pause)
            #expect(!r.pending.contains { if case .correct = $0 { true } else { false } }, "\(isLate)")
            if isLate {
                #expect(r.s.popup == nil)
                slow.forEach { r.reply($0) }
                #expect(r.pending.contains(.correct(keys: "kouenniiku", left: "今日は")))
                r.answer()
            }
            #expect(r.rows.first == "公園に行くⓘ", "\(isLate)")
            #expect(r.s.popup?.offset == 3, "\(isLate)")
        }
    }

    @Test func offerDoesNotChangeWhatIsCommitted() {
        var r = stopped()
        let seen = r.s.preedit.text
        r.eisu()
        #expect(r.inserted == [seen])
        r = stopped()
        r.key(.enter)
        #expect(r.inserted == [seen])
    }

    /// 選択中は入力どおりのキー入力を保持し、確定や次の操作で訂正後のものに入れ替える
    @Test func choosingTheFix() {
        var r = stopped()
        r.key(.space)
        #expect(r.shown == "今日は|[公園に行く]")
        #expect(r.chosen == "公園に行く")
        #expect(r.s.segments[1].keys.typed == "kouenniiku")
        var c = r
        c.key(.enter)
        #expect(c.s.segments.map(\.reading) == ["きょうは", "こうえんにいく"])
        #expect(c.s.segments[1].keys.typed == "kouennniiku")
        r.eisu()
        #expect(r.inserted == ["今日は公園に行く"])
        #expect(r.learned.last?.map(\.reading).joined() == "きょうはこうえんにいく")
        #expect(r.learned.last?.last?.isChosen == true)
        #expect(r.s.last.map(\.reading) == ["きょうは", "こうえんにいく"])
    }

    /// 別の行に移ると、入力どおりのキー入力に戻る
    @Test func escapeRestoresWhatWasTyped() {
        var r = stopped()
        r.key(.space)
        r.key(.escape)
        #expect(r.s.preedit.text == "今日は公園良い区")
        r.keys(.escape, .escape)
        #expect(r.shown == "きょうはこうえんいいく")
        r.key(.escape)
        #expect(r.s.isEmpty)
        #expect(r.inserted == [])
        r = stopped()
        r.keys(.space, .space)
        #expect(r.shown == "今日は|[公演良い区]")
        #expect(r.s.segments[1].keys.typed == "kouenniiku")
        r.key(.shiftSpace)
        #expect(r.shown == "今日は|[公園に行く]")
        r.key(.escape)
        #expect(r.s.preedit.text == "今日は公園良い区")
    }

    @Test func typingAndDeletingAfterChoosingTheFix() {
        var r = stopped()
        r.key(.space)
        r.type("yo")
        #expect(r.s.preedit.text == "今日は公園に行くよ")
        r.keys(.backspace, .backspace)
        #expect(r.s.preedit.text == "今日はこうえんにい")
        r.type("ku")
        r.eisu()
        #expect(r.text == r.inserted.joined())
        #expect(r.text.hasPrefix("今日は"))
        #expect(r.learned.last?.map(\.reading).joined() == "きょうはこうえんにいく")
        // return で候補を閉じた後も、esc で選択前に戻る
        r = stopped()
        r.keys(.space, .enter, .escape)
        #expect(r.s.preedit.text == "今日は公園良い区")
    }

    /// 前の文節が変換済みなら、残りの部分だけを訂正する
    @Test func earlierClausesStay() {
        var r = Rig(mistyped, lists)
        r.fixes["kouenniiku"] = ("kouennniiku", "公園/こうえん に 行く/いく")
        r.type(typed)
        #expect(r.shown == "今日は公園良い区")
        r.pause()
        #expect(r.rows.first == "公園に行くⓘ")
        #expect(r.marks.first == .corrected)
        #expect(r.s.popup?.offset == 3)
        r.key(.space)
        #expect(r.shown == "今日は|[公園に行く]")
        r.eisu()
        #expect(r.inserted == ["今日は公園に行く"])
    }

    /// 訂正箇所が最後の2文節より前なら、訂正の候補だけをその文節から出す
    @Test func fixBeforeTheLastTwoClauses() {
        var r = Rig("気泡/きほう は 公園/こうえん に 行く/いく", ["こうえんにいく": ["公演に行く"]])
        r.probability = 0.5
        r.fixes["kihouhakouennniiku"] = ("kyouhakouennniiku", "今日/きょう は 公園/こうえん に 行く/いく")
        r.type("kihouhakouennniiku")
        r.pause()
        #expect(r.rows == ["今日は公園に行くⓘ"])
        #expect(r.s.popup?.offset == 0)
        #expect(r.shown == "気泡は公園に行く")
        r.key(.space)
        #expect(r.shown == "[今日は公園に行く]")
        r.key(.escape)
        #expect(r.shown == "気泡は公園に行く")
    }

    /// 英字が残っていてほかの候補が無い場合も、訂正の候補は出す
    @Test func strayLetterFixIsOffered() {
        var r = Rig("明日/あした の 会議/かいぎ の 資料/しりょう")
        r.fixes["asitanokaignosiryou"] = ("asitanokaiginosiryou", "明日/あした の 会議/かいぎ の 資料/しりょう")
        r.type("asitanokaignosiryo")
        r.pause()
        #expect(r.s.popup == nil)  // 入力途中の子音がある間は訂正しない
        r.type("u")
        #expect(r.shown == "明日のかいgのしりょう")
        r.pause()
        #expect(r.rows == ["明日の会議の資料ⓘ"])
        #expect(r.marks == [.corrected])
        #expect(r.shown == "明日のかいgのしりょう")
        var c = r
        c.eisu()
        #expect(c.inserted == ["明日のかいgのしりょう"])
        r.key(.space)
        #expect(r.shown == "[明日の会議の資料]")
        c = r
        c.key(.escape)
        #expect(c.shown == "明日のかいgのしりょう")
        r.eisu()
        #expect(r.inserted == ["明日の会議の資料"])
        #expect(r.learned.last?.map(\.reading).joined() == "あしたのかいぎのしりょう")
        #expect(r.s.last.map(\.keys.typed) == ["asitanokaiginosiryou"])
    }

    /// 入力どおりの読みで同じ表記に変換できていれば、訂正の候補を出さない
    @Test func sameSurfaceIsNotOffered() {
        var r = Rig("続けて/つずけて みる", ["つずけてみる": ["続けて見る"]])
        r.probability = 0.5
        r.fixes["tuzuketemiru"] = ("tuduketemiru", "続けて/つづけて みる")
        r.type("tuzuketemiru")
        r.pause()
        #expect(r.shown == "続けてみる")
        #expect(r.rows == ["続けて見る"])
        #expect(!r.marks.contains(.corrected))
    }

    @Test func staleFixIsIgnored() {
        var r = stopped()
        #expect(r.marks.first == .corrected)
        r.type("y")
        #expect(r.s.popup == nil)
        r.type("o")
        r.pause()
        #expect(!r.marks.contains(.corrected))
        let late = Rig.fix(typed, fixed.keys, Rig.words(fixed.words))
        for keys: [Key] in [[.char("y"), .char("o")], [.space], [.escape], [.backspace]] {
            r = stopped(isSlow: true)
            r.pending = []
            keys.forEach { r.key($0) }
            r.answer()
            r.pause()
            r.answer()
            let before = r.rows
            r.run(r.s.corrected(late, keys: typed, left: ""))
            #expect(r.rows == before, "\(keys)")
            #expect(!r.marks.contains(.corrected), "\(keys)")
        }
    }

    /// 句読点の後も訂正の候補は出す（Apple と同じ）
    @Test func fixIsOfferedAfterPunctuation() {
        var r = Rig("今日/きょう は 公園/こうえん 良/い い 区/く 、", ["こうえんいいく、": ["公演良い区、"]])
        r.probability = 0.5
        r.fixes[typed + ","] = (fixed.keys + ",", fixed.words + " 、")
        r.type(typed + ",")
        r.pause()
        #expect(r.rows == ["公園に行く、ⓘ"])
        #expect(r.marks == [.corrected])
        #expect(r.shown == "今日は公園良い区、")
        var c = r
        c.eisu()
        #expect(c.inserted == ["今日は公園良い区、"])
        r.key(.space)
        #expect(r.shown == "今日は|[公園に行く、]")
        c = r
        c.key(.escape)
        #expect(c.s.preedit.text == "今日は公園良い区、")
        r.type("yo")
        r.eisu()
        #expect(r.text == "今日は公園に行く、よ")
    }

    /// 訂正の精度が低い入力（入力途中の子音、delete の直後、短い読みなど）では依頼しない
    @Test func doesNotAskWhenUnsure() {
        func asks(_ prepare: (inout Rig) -> Void) -> Bool {
            var r = Rig(mistyped, lists)
            r.probability = 0.5
            r.english = ["issue": "issue"]
            prepare(&r)
            r.isSlow = true
            r.pause()
            return r.pending.contains { if case .correct = $0 { true } else { false } }
        }
        #expect(asks { $0.type("kyouhakouenniiku") })
        #expect(asks { $0.type("kyouhakouenniikun") })
        #expect(!asks { $0.type("kyouhakouenniikuk") })
        #expect(
            !asks {
                $0.type("kyouhakouenniikuu")
                $0.key(.backspace)
            })
        #expect(
            !asks {
                $0.type("kyouha")
                $0.key(.option("[", shift: false))
                $0.type("kouenniiku")
            })
        #expect(
            !asks {
                $0.s.options.fullWidthDigits = true
                $0.type("12gatunikouenniiku")
            })
        #expect(asks { $0.type("12gatunikouenniiku") })
        #expect(!asks { $0.type("issuewomiru") })
        #expect(!asks { $0.type("kyou") })
        #expect(
            !asks {
                $0.s.options.fixesTypos = false
                $0.type("kyouhakouenniiku")
            })
        #expect(
            asks {
                $0.s.options.predicts = false
                $0.type("kyouhakouenniiku")
            })
    }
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
        #expect(r.s.popup == nil)
        #expect(r.s.preedit.text.hasSuffix("公園に行く"))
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
