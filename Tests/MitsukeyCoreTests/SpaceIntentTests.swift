import Testing

@testable import MitsukeyCore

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
        #expect(learned.map(\.surface) == ["会議", "k"] && learned.map(\.reading) == ["かいぎ", "k"])
        #expect(!learned.contains { $0.isChosen })
    }

    /// 元の表示に戻した後の入力と削除でも、表記と読みが一致すること
    @Test func goingBackThenTyping() {
        var r = rig()
        r.key(.up)
        r.type("a")
        #expect(r.s.preedit.text == "会議kあ" && r.s.reading == "かいぎkあ")
        r.keys(.backspace, .backspace)
        #expect(r.s.preedit.text == "会議" && r.s.reading == "かいぎ")
        r.eisu()
        #expect(r.inserted == ["会議"])
        #expect(r.learned.last?.map(\.surface) == ["会議"])
    }

    /// 候補のまま確定すると子音を捨てる（Apple と同じ）
    @Test func takingSuggestionDropsTheStrayLetter() {
        var r = rig()
        r.eisu()
        #expect(r.inserted == ["懐疑"] && r.learned.last?.map(\.reading) == ["かいぎ"])
    }
}
