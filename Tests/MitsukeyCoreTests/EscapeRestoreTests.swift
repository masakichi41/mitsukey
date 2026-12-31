import Testing

@testable import MitsukeyCore

/// 文節の選択中に変換や確定が進んでも、esc で選択前の文に正しく戻ること
@Suite struct EscapeRestore {
    private let walk = "今日/きょう は 公園/こうえん に 友達/ともだち と 散歩/さんぽ に 行く/いく"

    /// 待機中に自動確定した先頭の文節まで戻すと、文字が二重になる
    @Test func escapeAfterAutoCommitDuringWait() {
        var r = Rig(walk)
        r.type("kyouhakouennnitomodatitosannponiik")
        let before = r.inserted.joined()
        // 最後の変換が届く前にスペースを押す
        r.isSlow = true
        r.type("u")
        r.key(.space)
        r.answer()
        #expect(r.s.isWaiting == false)
        let committed = r.inserted.joined()
        r.key(.escape)
        #expect(before.isEmpty && committed == "今日は")
        #expect(
            !r.s.preedit.text.contains("今日") && !r.s.preedit.text.hasPrefix("きょう"),
            "確定した「今日は」が、変換中の文字にも戻っている: \(r.s.preedit.text)")
        r.eisu()
        #expect(r.inserted.joined().components(separatedBy: "今日").count == 2, "\(r.inserted)")
        #expect(r.learned.last?.map(\.reading).joined() == "きょうはこうえんにともだちとさんぽにいく")
    }

    /// 見込みが低くかなで表示していた語が、esc の後の確定で漢字にならないこと
    @Test(arguments: [Key.space, .left, .right, .down]) func escapeThenCommitKeepsWhatWasShown(_ key: Key) {
        var r = Rig("会議/かいぎ の 資料/しりょう")
        r.probability = 0.1
        r.type("kaiginosiryou")
        r.pause()
        let shown = r.s.preedit.text
        #expect(shown == "かいぎのしりょう")
        r.keys(key, .escape)
        #expect(r.s.preedit.text == shown)
        r.eisu()
        #expect(r.inserted.joined() == shown)
    }

    /// 変換を依頼し直すと、同じ応答がもう一度届いて先頭の文節が確定してしまう
    @Test func escapeDoesNotAskAgainForEnglishMixedText() {
        var r = Rig()
        r.english = ["github": "GitHub"]
        r.type("githubnogamenwo")
        r.pause()
        let shown = r.s.preedit.text
        #expect(shown.hasPrefix("GitHub"))
        r.isSlow = true
        r.keys(.space, .escape)
        #expect(r.s.preedit.text == shown)
        #expect(!r.pending.contains { if case .convertKeys = $0 { true } else { false } })
        r.eisu()
        #expect(r.inserted.joined() == shown)
    }
}
