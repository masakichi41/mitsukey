import Testing

@testable import MitsukeyCore

/// つづりのまま入力した英単語を、いつ英語として表示するか
@Suite struct SpelledWords {
    private func rig(_ sentence: String, _ words: [String: [(String, String)]]) -> Rig {
        var r = Rig(sentence)
        for (keys, w) in words { r.keyWords[keys] = w.map { KeyWord($0.0, keys: $0.1) } }
        return r
    }

    @Test func listTellsWordsApart() {
        // commit は「こ」を c で入力するため英字が残り、一覧に載せる必要が無い
        #expect(
            EnglishWords.occurs(in: "kinouissuewo") && EnglishWords.occurs(in: "editsuru")
                && !EnglishWords.occurs(in: "kinounohanasi"))
        #expect(
            EnglishWords.isDoubtful("issue") == false && EnglishWords.isDoubtful("main") == true
                && EnglishWords.isDoubtful("howait") == nil)
    }

    /// main は「毎日」の途中かもしれないため、続きの入力、停止、確定まで待つ
    @Test func doubtfulWordWaits() {
        let words = ["main": [("main", "main")], "mainwo": [("main", "main"), ("を", "wo")]]
        var r = rig("毎日/まいにち", words)
        r.type("main")
        #expect(!r.shown.contains("main"))
        var paused = r
        paused.pause()
        #expect(paused.shown == "main")
        var done = r
        done.eisu()
        #expect(done.inserted == ["main"])
        var on = r
        on.type("wo")
        #expect(on.shown == "mainを")
        r.type("iti")
        #expect(r.shown == "毎日")
        r.eisu()
        #expect(r.inserted == ["毎日"])
        // 日本語の入力に現れない語は、すぐに表示する
        var i = rig("", ["issue": [("issue", "issue")]])
        i.type("issue")
        #expect(i.shown == "issue")
    }

    /// 変換エンジンが未知のつづりのまま返したもの（howait の途中）は、英語とみなさない
    @Test func unknownSpellingIsNotEnglish() {
        var r = rig("ホワイト/ほわいと", ["howait": [("Howait", "howait")]])
        r.type("howait")
        #expect(!r.shown.contains("Howait"))
        r.type("o")
        #expect(r.shown == "ホワイト")
    }

    @Test func staleEnglishIsReplaced() {
        var r = rig(
            "",
            [
                "camer": [("Camer", "camer")], "camera": [("カメラ", "camera")],
                "camerawo": [("カメラ", "camera"), ("を", "wo")],
            ])
        r.type("camer")
        #expect(r.shown == "Camer")
        r.type("a")
        #expect(r.shown == "カメラ")
        r.type("wo")
        #expect(r.shown == "カメラを")
        r.eisu()
        #expect(r.inserted == ["カメラを"])
        // 読みに英字が残っているため、学習しない
        #expect(r.learned.last?.filter(\.isConverted).map(\.surface) == ["を"])
    }
}
