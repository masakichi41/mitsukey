import Testing

@testable import MitsukeyCore

/// Session から分離した小さな規則
@Suite struct PartsTests {
    /// クライアントから読んだ文と、入力した文をつなげる
    @Test(arguments: [
        ("今日は", "今日は GitHubを", "今日は GitHubを"), ("昨日は雨。今日は", "今日は GitHubを", "昨日は雨。今日は GitHubを"),
        ("昨日は雨", "今日は", "昨日は雨。今日は"), ("昨日は雨。今日は", "は", "昨日は雨。今日は"), ("", "今日は", "今日は"), ("今日は", "", "今日は"),
        // 1文字だけの一致は、偶然の重なりとみなす
        ("今日は", "はい、", "今日は。はい、"),
        ("昨日は雨", "今日はいい天気なので、友達と公園で遊ぶ。", "今日はいい天気なので、友達と公園で遊ぶ。"),
    ])
    func linesAreJoined(_ typed: String, _ line: String, _ joined: String) {
        var t = TypedText(typed)
        let isChanged = t.join(line)
        #expect(t.text == joined)
        #expect(isChanged == (typed != joined))
    }

    @Test func sentenceEnds() {
        var t = TypedText("今日は雨")
        t.deleteLast()
        #expect(t.text == "今日は")
        t.endSentence()
        t.endSentence()
        #expect(t.text == "今日は。")
        t.deleteLast()
        #expect(t.text == "今日は。")
        t.append("明日も")
        t.deleteLast()
        #expect(t.text == "今日は。明日")
        t = TypedText()
        t.endSentence()
        #expect(t.text == "")
        #expect(TypedText(String(repeating: "あ", count: 50)).text.count == 40)
        t = TypedText(String(repeating: "あ", count: 40))
        t.append("いう")
        #expect(t.text.count == 42)
        t.trim()
        #expect(t.text.count == 40 && t.text.hasSuffix("いう"))
    }

    /// JIS キーボードの ¥ と「ろ」のキー（¥ は US の \ と同じ）
    @Test(arguments: [
        (KeyPress(code: 93, base: "¥", typed: "¥"), "￥"), (KeyPress(code: 93, shift: true, base: "¥", typed: "|"), "｜"),
        (KeyPress(code: 93, option: true, base: "¥", typed: "\\"), "＼"),
        (KeyPress(code: 94, base: "_", typed: "_"), "＿"), (KeyPress(code: 94, shift: true, base: "_", typed: "_"), "_"),
        (KeyPress(code: 42, base: "\\", typed: "\\"), "￥"),
        (KeyPress(code: 42, option: true, base: "\\", typed: "«"), "＼"),
    ])
    func keysOfJISWork(_ press: KeyPress, _ shown: String) throws {
        var s = Session()
        #expect(s.handle(try #require(Key(press))).consumed)
        #expect(s.preedit.text == shown)
    }

    /// 順番: 訂正、変換の候補2件、予測、残りの変換の候補（表示中の変換と読みは除き、4行まで）
    @Test func suggestionsAreOrdered() {
        func c(_ s: String) -> Choice { Choice(s, "よみ") }
        let same = ["会議の", "懐疑の", "かいぎの", "海技の", "快擬の", "回議の", "会議野"].map(c)
        func rows(_ corrected: Choice? = nil, _ predictions: [Choice] = []) -> [String] {
            Suggestions.rows(
                visible: "会議の", reading: "かいぎの", choices: same, corrected: corrected, predictions: predictions
            ).map(\.text)
        }
        #expect(rows() == ["懐疑の", "海技の", "快擬の", "回議の"])
        #expect(rows(nil, [c("会議の資料を"), c("会議の資料を送ります")]) == ["懐疑の", "海技の", "会議の資料を", "会議の資料を送ります"])
        #expect(rows(nil, [c("会議の資料を")]) == ["懐疑の", "海技の", "会議の資料を", "快擬の"])
        #expect(rows(c("会議を")) == ["会議を", "懐疑の", "海技の", "快擬の"])
        #expect(rows(c("会議を"), [c("会議を"), c("会議の資料を")]) == ["会議を", "懐疑の", "海技の", "会議の資料を"])
    }
}
