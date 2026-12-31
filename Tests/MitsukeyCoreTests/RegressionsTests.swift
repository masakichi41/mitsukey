import Testing

@testable import MitsukeyCore

/// 不具合の再発防止
@Suite struct Regressions {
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
            #expect(r.shown == "[GitHub]", "\(k)")
            r.eisu()
            #expect(r.inserted == ["GitHub"], "\(k)")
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
        func stats(_ n: Int) -> ReadingStats { .flat(n) }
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
            #expect(r.inserted.joined().hiragana == kana + "ZETA", "\(keys)")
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
