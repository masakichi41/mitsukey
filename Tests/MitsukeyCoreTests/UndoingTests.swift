import Testing

@testable import MitsukeyCore

/// Apple の日本語入力と同じキー操作で、同じ表示になることを確かめる（変換結果は台本で固定）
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
            #expect(r.shown == "かいぎ" + mark, "\(mark)")
            r.key(.escape)
            #expect(r.s.isEmpty, "\(mark)")
            #expect(r.inserted == [], "\(mark)")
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
            #expect(d.s.preedit.text == text, "\(end)")
            d.key(.escape)
            #expect(d.s.isEmpty, "\(end)")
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
        #expect(before.isEmpty)
        #expect(committed == "今日は")
        #expect(!r.s.preedit.text.contains("今日"), "確定した「今日は」が、変換中の文字にも戻っている: \(r.s.preedit.text)")
        #expect(!r.s.preedit.text.hasPrefix("きょう"), "確定した「今日は」が、変換中の文字にも戻っている: \(r.s.preedit.text)")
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
