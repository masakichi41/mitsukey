import Testing

@testable import MitsukeyCore

/// Apple の日本語入力と同じキー操作で、同じ表示になることを確かめる（変換結果は台本で固定）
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
            #expect(!consumed, "\(k)")
        }
    }
}
