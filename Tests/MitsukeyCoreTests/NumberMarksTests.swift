import Testing

@testable import MitsukeyCore

@Suite struct NumberMarks {
    /// 変換エンジンが「。」「、」「ー」で返しても、数字の一部として半角の記号を保つ
    @Test func numberMarksAfterEnglishWord() {
        for (typed, mark) in [("issue1.5", "。"), ("issue1,000", "、"), ("issue3-4", "ー")] {
            var r = Rig()
            r.english = ["issue": "issue"]
            let digits = typed.dropFirst(5).split(whereSeparator: { !$0.isNumber }).map(String.init)
            let key = String(typed.dropFirst(5).first { !$0.isNumber }!)
            r.keyWords = [
                typed: [
                    KeyWord("issue", keys: "issue"), KeyWord(digits[0], keys: digits[0]), KeyWord(mark, keys: key),
                    KeyWord(digits[1], keys: digits[1]),
                ]
            ]
            r.type(typed)
            r.pause()
            #expect(r.s.preedit.text == typed, "\(typed)")
            r.eisu()
            #expect(r.inserted.joined() == typed, "\(typed)")
            #expect(r.learned.last?.map(\.reading).joined() == typed, "\(typed)")
        }
    }

    /// 英字や数字に挟まれた . / - _ は入力どおりにする（日本語の中や、数字だけに挟まれた / は除く）
    @Test func marksInsideNames() {
        func typed(_ keys: String, _ words: [KeyWord]) -> String {
            var r = Rig()
            // 入力途中の「index」は英単語として返す
            r.english = ["index": "index"]
            r.keyWords = [keys: words]
            r.type(keys)
            r.pause()
            r.eisu()
            return r.inserted.joined()
        }
        func w(_ s: String, _ k: String) -> KeyWord { KeyWord(s, keys: k) }
        #expect(typed("index.ts", [w("index", "index"), w("。", "."), w("TS", "ts")]) == "index.ts")
        #expect(typed("src/main.rs", [w("src", "src"), w("・", "/"), w("main.rs", "main.rs")]) == "src/main.rs")
        #expect(
            typed("claude-3.5", [w("Claude", "claude"), w("ー", "-"), w("3", "3"), w("。", "."), w("5", "5")])
                == "Claude-3.5")
        #expect(typed("index_data", [w("index", "index"), w("＿", "_"), w("data", "data")]) == "index_data")
        // 全角の英字が混ざった結果は使わないが、全角の記号は英字とみなさない
        #expect(KeyWord.usable([w("issue", "issue"), w("ａ", "a")]) == nil)
        #expect(KeyWord.usable([w("issue", "issue"), w("＿", "_")]) != nil)
        #expect(typed("issue.desu", [w("issue", "issue"), w("。", "."), w("です", "desu")]) == "issue。です")
        #expect(
            typed("issueha12/27", [w("issue", "issue"), w("は", "ha"), w("12", "12"), w("・", "/"), w("27", "27")])
                == "issueは12・27")
        #expect(typed("issue-", [w("issue", "issue"), w("ー", "-")]) == "issueー")
        #expect(typed("-vissue", [w("ー", "-"), w("v", "v"), w("issue", "issue")]) == "ーvissue")
    }
}
