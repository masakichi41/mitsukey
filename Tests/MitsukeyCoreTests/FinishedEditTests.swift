import Testing

@testable import MitsukeyCore

/// Options.editsInPlace: return で直し終えた後は、esc でそれより前に戻らない
@Suite struct FinishedEdit {
    private static let script = """
        今日/きょう は 友達/ともだち と 公園/こうえん に 行く/いく \
        今日/きょう は 友達/ともだち と 家族/かぞく と 公園/こうえん に 行く/いく
        """
    private static let lists = ["かぞくと": ["家族と", "かぞくと"], "いく": ["行く", "育"]]

    /// 文の途中に「かぞくと」を足し、スペースで変換してから return で文末に戻った状態
    private func finished() -> Rig {
        var r = Rig(Self.script, Self.lists)
        r.s.options.editsInPlace = true
        r.type("kyouhatomodatitokouennniiku")
        r.pause()
        r.keys(.left, .left, .left)
        r.type("kazokuto")
        // 1回目の return は候補を閉じ、2回目で文末に戻る（確定はしない）
        r.keys(.space, .enter, .enter)
        return r
    }

    /// 続けて別の文節を直している途中の esc は、文末に戻った時点の文に戻す
    @Test func escapeKeepsWhatReturnFinished() {
        var r = finished()
        #expect(r.shown == "今日は友達とかぞくと公園に行く")
        #expect(r.inserted.isEmpty)
        r.keys(.left, .optionLeft)
        r.type("a")
        #expect(r.shown == "今日は友達とかぞくと公園に|[いあく]")
        r.key(.escape)
        #expect(r.shown == "今日は友達とかぞくと公園に行く")
        #expect(r.caret == 15..<15)
        #expect(r.inserted.isEmpty)
    }

    /// 文節を選んでいるだけの esc も同じ
    @Test func escapeWhileChoosingKeepsWhatReturnFinished() {
        var r = finished()
        r.key(.left)
        #expect(r.shown == "今日は友達とかぞくと公園に|[行く]")
        r.key(.escape)
        #expect(r.shown == "今日は友達とかぞくと公園に行く")
        #expect(r.caret == 15..<15)
    }
}
