import Testing

@testable import MitsukeyCore

/// ⌥ で入力する記号と ⌥スペースが、英単語を含む文でもそのまま入ること
@Suite struct OptionSymbols {
    /// 英単語以外はカタカナで返る
    private func rig(_ sentence: String) -> Rig {
        var r = Rig(sentence)
        r.english = ["github": "GitHub", "issue": "issue"]
        return r
    }

    /// キー入力のままの変換に混ざると、【 が 9 に、… が ; になる
    @Test func afterEnglishWord() {
        var r = rig("画面/がめん")
        r.type("github")
        r.key(.option("9", shift: false))
        r.type("gamenn")
        #expect(r.s.preedit.text == "GitHub【ガメン")
        r.eisu()
        #expect(r.inserted.joined() == "GitHub【ガメン")

        r = rig("")
        r.type("issue")
        r.key(.option(";", shift: false))
        #expect(r.s.preedit.text == "issue…")
        r.eisu()
        #expect(r.inserted.joined() == "issue…")
    }

    @Test func spaceKeepsItsWidth() {
        var r = rig("今日/きょう は")
        r.type("kyouha")
        r.key(.optionSpace)
        r.type("issue")
        r.key(.optionSpace)
        r.eisu()
        #expect(r.inserted.joined() == "キョウハ\u{3000}issue\u{3000}")
    }

    @Test func beforeEnglishWord() {
        var r = rig("画面/がめん を")
        r.type("gamenwo")
        r.key(.option("9", shift: false))
        r.type("github")
        r.key(.option("0", shift: false))
        r.eisu()
        #expect(r.inserted.joined() == "ガメンヲ【GitHub】")
    }

    @Test func plainTextIsUnchanged() {
        var r = Rig("今日/きょう は ［/［ 会議/かいぎ")
        r.type("kyouha")
        r.key(.option("[", shift: false))
        r.type("kaigi")
        #expect(r.s.preedit.text == "今日は［会議")
        r.eisu()
        #expect(r.inserted.joined() == "今日は［会議")
    }

    /// 変換エンジンが記号の幅を変えて返しても、入力どおりにする
    @Test func symbolKeepsItsWidth() {
        #expect(
            KeyWord.usable([KeyWord("issue", keys: "issue"), KeyWord("[", keys: "［"), KeyWord("-", keys: "－")])?.map(
                \.surface) == ["issue", "［", "－"])
        var r = rig("")
        r.keyWords = ["issue［": [KeyWord("issue", keys: "issue"), KeyWord("[", keys: "［")]]
        r.type("issue")
        r.key(.option("[", shift: false))
        r.pause()
        r.eisu()
        #expect(r.inserted.joined() == "issue［")
    }

    @Test func deletingGoesBackThroughTheSymbol() {
        var r = rig("")
        r.type("github")
        r.key(.option("9", shift: false))
        r.type("a")
        var seen: [String] = []
        for _ in 0..<4 {
            r.key(.backspace)
            seen.append(r.s.preedit.text)
        }
        #expect(seen == ["GitHub【", "GitHub", "GitHu", "GitH"])
    }
}
