import Testing

@testable import MitsukeyCore

/// Apple の日本語入力と同じキー操作で、同じ表示になることを確かめる（変換結果は台本で固定）
@Suite struct Scripts {
    @Test func functionKeysChangeWhole() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouenn")
        r.key(.script(.katakana))
        #expect(r.shown == "キョウハコウエン")
        r.key(.script(.hiragana))
        #expect(r.shown == "きょうはこうえん")
        r.key(.script(.wideRoman))
        #expect(r.shown == "ｋｙｏｕｈａｋｏｕｅｎｎ")
        r.key(.script(.roman))
        #expect(r.shown == "kyouhakouenn")
        #expect(r.caret == 12..<12)
    }

    /// 学習すると、次の「きょうは」が「キョウハ」になる
    @Test func changingScriptIsNotLearned() {
        var r = Rig(park, parkLists)
        r.type("kyouha")
        r.key(.script(.katakana))
        r.key(.enter)
        #expect(r.inserted == ["キョウハ"])
        #expect(r.learned.joined().filter(\.isConverted).isEmpty)
        // 文字種の変更後に候補から選び直した場合は学習する
        r.type("kyouha")
        r.key(.left)
        r.key(.script(.katakana))
        r.keys(.space, .space)
        r.keys(.enter, .enter)
        #expect(r.learned.last!.contains { $0.isChosen && $0.isConverted })
    }

    @Test func functionKeysChangeFocusedClause() {
        var r = Rig(park, parkLists)
        r.type("kyouhakouenn")
        r.keys(.left, .script(.katakana))
        #expect(r.shown == "今日は|[コウエン]")
        #expect(r.s.popup == nil)
        r.key(.enter)
        #expect(r.inserted == ["今日はコウエン"])
    }

    @Test func typingContinuesAfterFunctionKey() {
        var r = Rig(park, parkLists)
        r.type("kyou")
        r.key(.script(.katakana))
        r.type("ha")
        #expect(r.shown == "キョウは")
        #expect(r.caret == 4..<4)
    }

    @Test func capitalStartsLatin() {
        var r = Rig(park)
        r.type("kyouhaGitHubwotukau")
        #expect(r.shown == "今日はGitHubwotukau")
        r.pause()
        #expect(r.s.popup == nil)
        r.key(.space)
        #expect(r.shown == "今日はGitHubwotukau ")
        r.key(.enter)
        #expect(r.inserted == ["今日はGitHubwotukau "])
    }

    /// 変換エンジンが半角で返しても、記号は入力時の幅を保つ（数字や英字の直後は半角）
    @Test func symbolsKeepTypedWidth() {
        var r = Rig("愛:/あい： は")
        r.type("ai:")
        r.pause()
        #expect(r.shown == "愛：")
        r.type("ha")
        r.pause()
        #expect(r.shown == "愛：は")
        r.eisu()
        #expect(r.inserted == ["愛：は"])
        #expect(Rig.words("3/3 +/＋ 4/4 は").withTypedWidths.surface == "3+4は")
        #expect(Rig.words("mail/mail @/＠ 例/れい").withTypedWidths.surface == "mail@例")
        #expect(Rig.words("田中/たなか &/＆ 佐藤/さとう").withTypedWidths.surface == "田中＆佐藤")
        #expect(Rig.words("１０/10 時/じ").withTypedWidths.surface == "10時")
        #expect(Rig.words("C++/しーぷらぷら").withTypedWidths.surface == "C++")
    }

    @Test func symbolsAndDigits() {
        var r = Rig()
        r.type("/[]~!?-,.")
        #expect(r.shown == "・「」〜！？ー、。")
        var h = Rig()
        h.type("2026")
        #expect(h.shown == "2026")
        var f = Rig()
        f.s.options.fullWidthDigits = true
        f.type("2026")
        #expect(f.shown == "２０２６")
        f.key(.keypad("5"))
        #expect(f.shown == "２０２６5")
    }

    /// 幅は設定で選ぶものなので、Apple と違い、文の候補より後ろに出す
    @Test func otherDigitWidthIsOffered() {
        var r = Rig("3人/3にん", ["3にん": ["3人", "3任"]])
        r.type("3ninn")
        #expect(r.shown == "3人")
        r.pause()
        #expect(r.rows == ["3任", "３人"])
        var w = Rig("3人/３にん", ["３にん": ["3人", "三人"]])
        w.s.options.fullWidthDigits = true
        w.type("3ninn")
        #expect(w.shown == "３人")
        w.pause()
        #expect(w.rows == ["三人", "3人"])
    }

    @Test func punctuationInsideNumbers() {
        func steps(_ t: String, wide: Bool = true) -> [String] {
            var r = Rig()
            r.s.options.fullWidthDigits = wide
            return t.map {
                r.type(String($0))
                return r.shown
            }
        }
        #expect(steps("1.5b") == ["１", "１。", "１.５", "１.５b"])
        #expect(steps("1,000") == ["１", "１、", "１、０", "１、００", "１,０００"])
        #expect(steps("10:30").last == "１０：３０")
        // 数字の間の - は長音にしない
        #expect(steps("3-4") == ["３", "３ー", "３−４"])
        #expect(steps("090-1234", wide: false).last == "090-1234")
        #expect(steps("a-1", wide: false).last == "あー1")
        #expect(steps("10:30", wide: false).last == "10:30")
        #expect(steps("3.14", wide: false).last == "3.14")
        #expect(steps("a.5", wide: false).last == "あ。5")
    }

    /// Apple では「いPhone」「まcOS」になる入力を、英字にする
    @Test func latinWordsStartingInLowercase() {
        for w in ["iPhone", "eSIM", "macOS", "gitHub"] {
            var r = Rig()
            r.type(w)
            #expect(r.shown == w, "\(w)")
            r.key(.enter)
            #expect(r.inserted == [w], "\(w)")
        }
        // 日本語の後の大文字では、前の読みを英字にしない
        var r = Rig("新しい/あたらしい")
        r.type("atarasiiPC")
        #expect(r.shown == "新しいPC")
    }

    @Test func addressesTurnIntoLatin() {
        var r = Rig()
        r.type("http://a")
        #expect(r.shown == "http://a")
        r.type("www.b")
        #expect(r.shown == "http://awww.b")
    }

    @Test func lowercaseEnglish() {
        var r = Rig(park, ["かう": ["買う", "飼う"]])
        r.keyWords["macbook"] = [KeyWord("MacBook", keys: "macbook")]
        r.keyWords["macbookwo"] = [KeyWord("MacBook", keys: "macbook"), KeyWord("を", keys: "wo")]
        r.keyWords["macbookwokau"] = r.keyWords["macbookwo"]! + [KeyWord("買う", keys: "kau")]
        r.type("macboo")
        #expect(r.shown == "まcぼお")
        r.type("k")
        #expect(r.shown == "MacBook")
        r.type("w")
        #expect(r.shown == "MacBookw")
        r.type("okau")
        #expect(r.shown == "MacBookを買う")
        r.key(.left)
        #expect(r.shown == "MacBookを|[買う]")
        r.key(.left)
        #expect(r.shown == "[MacBookを]|買う")
        #expect(r.rows.contains("macbookを"))
        r.eisu()
        #expect(r.inserted == ["MacBookを買う"])
    }
}
