import Testing

@testable import MitsukeyCore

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
