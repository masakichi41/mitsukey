import Testing

@testable import MitsukeyCore

/// 英単語の末尾が次の文字とつながって読まれる入力（viewwo → っを、versionno → んお）
@Suite struct EnglishEnd {
    private func rig(_ words: [(String, String)]) -> Rig {
        var r = Rig("")
        for n in 1...words.count {
            let w = words.prefix(n).map { KeyWord($0.0, keys: $0.1) }
            r.keyWords[w.map(\.keys).joined()] = w
        }
        r.type(words.map(\.1).joined())
        return r
    }

    /// 後ろの1文字を消しても英単語は残り、停止や確定で変わらないこと
    @Test(arguments: [
        ("view", "を", "wo"), ("version", "を", "wo"), ("version", "の", "no"), ("commit", "た", "ta"),
        ("commit", "し", "si"), ("post", "す", "su"), ("push", "は", "ha"),
    ])
    func deletingAfterWordKeepsIt(word: String, kana: String, keys: String) {
        var r = rig([(word, word), (kana, keys)])
        r.pause()
        #expect(r.shown.replacing("|", with: "") == word + kana)
        r.key(.backspace)
        #expect(r.shown == word)
        var rested = r
        rested.pause()
        #expect(rested.shown == word)
        rested.eisu()
        #expect(rested.inserted == [word])
        #expect(rested.learned.joined().map(\.reading) == [word])
        r.type(keys)
        #expect(r.shown.replacing("|", with: "") == word + kana)
        r.eisu()
        #expect(r.inserted == [word + kana])
    }

    /// tsi は「つぃ」とも読めるが、edit と「した」に分けて学習する
    @Test func wordAndNextClauseAreLearnedApart() {
        var r = rig([("今日", "kyou"), ("は", "ha"), ("edit", "edit"), ("した", "sita"), ("会議", "kaigi")])
        r.eisu()
        #expect(r.inserted.joined() == "今日はeditした会議")
        #expect(
            r.learned.joined().map { "\($0.surface)/\($0.reading)" } == [
                "今日/きょう", "は/は", "edit/edit", "した/した", "会議/かいぎ",
            ])
    }

    private func english(_ all: [String: [(String, String)]], _ typed: String) -> Rig {
        var r = Rig("")
        for (k, w) in all { r.keyWords[k] = w.map { KeyWord($0.0, keys: $0.1) } }
        r.type(typed)
        return r
    }

    /// 消して再入力したときに「Hydraチオン」にならず、1語に戻ること
    @Test func retypingJoinsTheWordAgain() {
        var r = english(
            [
                "hydra": [("Hydra", "hydra")], "hydratioa": [("Hydra", "hydra"), ("チオア", "tioa")],
                "hydration": [("hydration", "hydration")],
            ], "hydratioa")
        #expect(r.shown == "Hydraチオア")
        r.key(.backspace)
        #expect(r.shown == "Hydra|ちお")
        r.pause()
        #expect(r.shown == "Hydra|ちお")
        // かなに戻した部分は学習しない
        var done = r
        done.eisu()
        #expect(done.inserted == ["Hydraちお"])
        #expect(done.learned.joined().filter(\.isConverted).map(\.surface) == ["Hydra"])
        r.type("n")
        #expect(r.shown == "hydration")
    }

    /// 日本語だけの文と同じく、消している文節だけをかなに戻す
    @Test func deletingJapaneseTailGoesClauseByClause() {
        var r = english(
            ["databasewokousinnsuru": [("database", "database"), ("を", "wo"), ("更新", "kousinn"), ("する", "suru")]],
            "databasewokousinnsuru")
        r.key(.backspace)
        #expect(r.shown == "databaseを更新|す")
        r.key(.backspace)
        #expect(r.shown == "databaseを更新")
        var done = r
        done.eisu()
        #expect(done.inserted == ["databaseを更新"])
        #expect(done.learned.joined().filter(\.isConverted).map(\.surface).suffix(1) == ["更新"])
        r.key(.backspace)
        #expect(r.shown == "databaseを|こうし")
        // 語の途中に文節の区切りがあっても、最後の語だけを戻す
        var long = english(
            [
                "mainnoraberuwokaetekomitto": [
                    ("main", "main"), ("の", "no"), ("ラベルを変え", "raberuwokae"), ("て", "te"), ("コミット", "komitto"),
                ]
            ], "mainnoraberuwokaetekomitto")
        #expect(long.shown == "mainのラベルを変えてコミット")
        long.key(.backspace)
        #expect(long.shown == "mainのラベルを変えて|こみっ")
    }

    @Test func wordComesBackAfterDeletingExtra() {
        let words = [
            "issue": [("issue", "issue")], "design": [("design", "design")],
            "designia": [("で", "de"), ("Sign", "sign"), ("ia", "ia")],
        ]
        var r = english(words, "issue")
        #expect(r.shown == "issue")
        r.type("ru")
        #expect(!r.shown.contains("issue"))
        r.key(.backspace)
        #expect(r.shown == "issue")
        r.pause()
        r.eisu()
        #expect(r.inserted == ["issue"])
        var d = english(words, "designia")
        d.key(.backspace)
        d.key(.backspace)
        #expect(d.shown == "design")
        d.eisu()
        #expect(d.inserted == ["design"])
        // 表示していた view を、未知のつづりの eview にしない
        var v = english(
            ["eviewwo": [("衣", "e"), ("view", "view"), ("を", "wo")], "eview": [("eview", "eview")]], "eviewwo")
        #expect(v.shown == "衣viewを")
        v.key(.backspace)
        #expect(v.shown == "衣view")
    }

    /// 「画面」を消している途中の game を英単語にしない
    @Test func deletingJapaneseAfterEnglishStaysJapanese() {
        var r = english(
            [
                "reactdegamenn": [("React", "react"), ("で", "de"), ("画面", "gamenn")],
                "reactdegame": [("React", "react"), ("で", "de"), ("game", "game")],
            ], "reactdegamenn")
        #expect(r.shown == "Reactで画面")
        r.key(.backspace)
        #expect(r.shown == "Reactで|がめ")
        r.key(.backspace)
        #expect(r.shown == "Reactで|が")
        // 前の語の「っ」は残す
        var t = english(
            ["reactdetyotto": [("React", "react"), ("で", "de"), ("ちょっ", "tyot"), ("と", "to")]], "reactdetyotto")
        t.key(.backspace)
        #expect(t.shown.replacing("|", with: "") == "Reactでちょっ")
        t.pause()
        t.eisu()
        #expect(t.inserted == ["Reactでちょっ"])
        // 助詞で分かれた英単語を、1つの未知のつづりにまとめない
        var s = english(
            [
                "reactdeswift": [("React", "react"), ("で", "de"), ("Swift", "swift")],
                "reactdeswif": [("Reactdeswif", "reactdeswif")],
            ], "reactdeswift")
        #expect(s.shown == "ReactでSwift")
        s.key(.backspace)
        #expect(s.shown == "ReactでSwif")
    }

    /// Merges → merge のように既知の語になったら小文字に戻す（Slack のような名前は除く）
    @Test func capitalOfUnknownSpellingGoesAway() {
        let words = [
            "prwomerges": [("PR", "pr"), ("を", "wo"), ("Merges", "merges")],
            "prwomerge": [("PR", "pr"), ("を", "wo"), ("merge", "merge")], "slacks": [("Slacks", "slacks")],
            "slack": [("Slack", "slack")],
        ]
        var r = english(words, "prwomerges")
        r.key(.backspace)
        #expect(r.shown == "PRをmerge")
        r.eisu()
        #expect(r.inserted == ["PRをmerge"])
        var n = english(words, "slacks")
        n.key(.backspace)
        #expect(n.shown == "Slack")
        n.eisu()
        #expect(n.inserted == ["Slack"])
    }

    /// 表示前の英単語の末尾を消しても、前の変換済みの文節をかなに戻さない
    @Test func deletingUnsettledEnglishKeepsKanjiBefore() {
        var r = Rig("昨日/きのう は")
        r.keyWords["kinouhachro"] = [
            KeyWord("昨日", keys: "kinou"), KeyWord("は", keys: "ha"), KeyWord("CHRO", keys: "chro"),
        ]
        r.type("kinouhachro")
        #expect(r.shown == "昨日はchろ")
        r.key(.backspace)
        #expect(r.shown.replacing("|", with: "") == "昨日はch")
        r.pause()
        r.eisu()
        #expect(r.inserted == ["昨日はch"])
    }

    /// Prwo と読んでいた入力が「PRを」と分かれたら、分かれたほうを使う
    @Test func splitAtParticleIsUsed() {
        var r = english(
            [
                "prwo": [("Prwo", "prwo")], "prwom": [("PR", "pr"), ("を", "wo"), ("m", "m")],
                "prwomerge": [("PR", "pr"), ("を", "wo"), ("merge", "merge")],
            ], "prwomerge")
        #expect(r.shown == "PRをmerge")
        r.eisu()
        #expect(r.inserted == ["PRをmerge"])
    }

    @Test func boundaryFollowsKeys() {
        let w = KeyWord.usable([KeyWord("middleウ", keys: "middle"), KeyWord("ェ", keys: "we")])
        #expect(w == [KeyWord("middle", keys: "middle"), KeyWord("ウェ", keys: "we")])
    }

    /// all だけでは英語と判定できないため、前の promise を先に確定しない
    @Test func wordKnownByItsNeighborStays() {
        let r = rig([
            ("promise", "promise"), (".", "."), ("all", "all"), ("使う", "tukau"), ("意味", "imi"), ("ある", "aru"),
            ("会議", "kaigi"),
        ])
        #expect(r.inserted.isEmpty)
        #expect(r.shown == "promise.all使う意味ある会議")
        var done = r
        done.eisu()
        #expect(done.inserted == ["promise.all使う意味ある会議"])
    }

    /// 後ろの文節を消した後も、英単語を1文字ずつ消せる
    @Test(arguments: [("access", "する", "suru"), ("version", "読む", "yomu"), ("commit", "する", "suru")])
    func deletingClauseAfterWord(word: String, next: String, keys: String) {
        var r = Rig("")
        r.s.options.editsInPlace = true
        for n in 0...3 {
            let k = String(word.dropLast(n))
            r.keyWords[k] = [KeyWord(k, keys: k)]
        }
        r.keyWords[word + keys] = [KeyWord(word, keys: word), KeyWord(next, keys: keys)]
        r.type(word + keys)
        r.key(.optionBackspace)
        #expect(r.shown == word)
        r.key(.backspace)
        #expect(r.shown == word.dropLast())
        r.key(.backspace)
        #expect(r.shown == word.dropLast(2))
    }

    /// 分けると読みの文字数が変わる（tsu → つ、t + su → tす）が、カーソルは1文字ずつ動く
    @Test func caretMovesOneByOne() {
        var r = Rig("")
        r.s.options.editsInPlace = true
        r.keyWords = [
            "post": [KeyWord("post", keys: "post")],
            "postsu": [KeyWord("post", keys: "post"), KeyWord("す", keys: "su")],
        ]
        r.type("postsu")
        r.pause()
        var at: [Int] = []
        for k in [Key.optionLeft, .optionLeft, .optionLeft, .optionRight, .optionRight] {
            r.key(k)
            at.append(r.caret.lowerBound)
        }
        #expect(at == [4, 3, 2, 3, 4])
        #expect(r.s.preedit.text == "postす")
        var whole = Rig("")
        whole.s.options.editsInPlace = true
        whole.keyWords = r.keyWords
        whole.type("postsu")
        whole.key(.whole)
        #expect(whole.shown == "post|[す]")
    }

    @Test func cutsInsideKana() {
        func cut(_ keys: String, _ n: Int) -> [String]? {
            var b = RomajiBuffer(typing: keys, fullWidthDigits: false)
            b.flush()
            return b.split(typed: [n, keys.count - n])?.map { "\($0.kana)/\($0.typed)" }
        }
        #expect(cut("tsita", 1) == ["t/t", "した/sita"])
        #expect(cut("nnyomu", 1) == ["ん/n", "にょむ/nyomu"])
        #expect(cut("tsu", 1) == ["t/t", "す/su"])
        // かなの境界なら読みは変わらず、文字数が合わなければ nil
        #expect(cut("sonnna", 4) == ["そん/sonn", "な/na"])
        #expect(RomajiBuffer(typing: "ka", fullWidthDigits: false).split(typed: [1]) == nil)
    }
}
