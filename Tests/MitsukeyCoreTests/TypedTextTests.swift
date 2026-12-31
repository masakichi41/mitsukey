import Testing

@testable import MitsukeyCore

/// 文脈として変換エンジンに渡す、カーソルの前の文
@Suite struct TypedTextTests {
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
        #expect(t.text.count == 40)
        #expect(t.text.hasSuffix("いう"))
    }
}
