import Foundation
import Testing

@testable import MitsukeyCore

/// モデルが予測した続きから、サジェストウィンドウの行を作る
@Suite struct PredictionRows {
    /// script を変換結果として typed まで入力した状態（見込みはどの文字も odds）
    private func rows(_ typed: String, _ script: String, odds: Double = 0.9, sure: Int? = nil, past: [String] = [])
        -> [String]
    {
        let words = Rig.words(script)
        var g = Prediction.Guess()
        g.text = String(words.reading.dropFirst(typed.count))
        g.odds = Array(repeating: odds, count: sure ?? g.text.count)
        let q = Prediction.Query(reading: typed, left: "", typed: typed, before: "", past: [])
        return Prediction.rows(q, g, words: words, past: past.map { Choice(Rig.words($0)) }).map(\.text)
    }

    /// 文節か入力中の語の末尾で区切り、見込みと減るキー入力の積が最大のものを出す
    @Test func cutsAtClausesAndTheWordBeingTyped() {
        #expect(rows("かいぎのし", "会議/かいぎ の 資料/しりょう を 送り/おくり ます") == ["会議の資料を送ります"])
        // 見込みのある文字数（sure）までで区切る
        #expect(rows("かいぎのし", "会議/かいぎ の 資料/しりょう を 送り/おくり ます", sure: 4) == ["会議の資料を"])
        #expect(rows("かいぎのし", "会議/かいぎ の 資料/しりょう を 送り/おくり ます", sure: 3) == ["会議の資料"])
        #expect(rows("かいぎのし", "会議/かいぎ の 資料/しりょう を 送り/おくり ます", sure: 2).isEmpty)
    }

    /// 入力したほうが早い予測は出さない
    @Test func skipsTheObvious() {
        #expect(rows("しりょう", "資料/しりょう を").isEmpty)
        // 語尾だけを足す予測は、キー入力が6回以上減る場合だけ出す
        #expect(rows("しりょうをおくり", "資料/しりょう を 送り/おくり ます").isEmpty)
        #expect(rows("しりょうをおくり", "", past: ["資料/しりょう を 送り/おくり ます", "資料/しりょう を 送り/おくり 確認/かくにん"]) == ["資料を送り確認"])
        #expect(rows("よろしくおねが", "よろしく お 願い/ねがい し ます") == ["よろしくお願いします"])
        // かなだけの語は、語尾とみなさない
        #expect(rows("ありがとう", "ありがとう ござい ます") == ["ありがとうございます"])
    }

    /// 数は文から予測できないため出さない
    @Test func doesNotGuessNumbers() {
        #expect(rows("あしたの", "明日/あした の 10時/じゅうじ に").isEmpty)
        #expect(rows("3じにかい", "3時/3じ に 会議/かいぎ が ある").first == "3時に会議がある")
    }

    /// 以前に確定した文の続きは後ろに置き、同じ読みなら1つにまとめる
    @Test func pastSentencesFollow() {
        #expect(
            rows("かいぎのし", "会議/かいぎ の 資料/しりょう を", past: ["会議/かいぎ の 仕様/しよう を", "懐疑/かいぎ の 資料/しりょう を"]) == [
                "会議の資料を", "会議の仕様を",
            ])
        #expect(rows("かいぎのし", "", past: ["会議/かいぎ の 仕様/しよう を"]) == ["会議の仕様を"])
    }
}

/// 入力の停止直前に依頼し、サジェストウィンドウを出すまでに届いた予測だけを使う
@Suite struct AskingPredictions {
    private static let phrase = ["かいぎの": ["会議の", "懐疑の"]]
    private func rig(_ typed: String = "kaigino") -> Rig {
        var r = Rig("明日/あす は 会議/かいぎ の 資料/しりょう を", Self.phrase)
        r.predicts = { q in [Choice(Rig.words("会議/かいぎ の 資料/しりょう を"))].filter { $0.words.reading.hasPrefix(q.typed) } }
        r.type(typed)
        return r
    }
    private func asked(_ r: Rig) -> [Prediction.Query] {
        r.pending.compactMap { if case .predict(let q) = $0 { q } else { nil } }
    }

    /// 停止ごとに1回だけ依頼し、行の先頭からの読みと、その前の表示中の文を渡す
    @Test func asksOncePerPause() {
        var r = rig()
        r.isSlow = true
        r.pause()
        #expect(asked(r) == [.init(reading: "かいぎの", left: "", typed: "かいぎの", before: "", past: [])])
        r.pending = []
        r.type("s")
        r.pause()
        #expect(asked(r).isEmpty)  // 入力途中の子音がある
        r.type("i")
        #expect(asked(r).isEmpty)
        r.answer()
        r.pause()
        #expect(asked(r).count == 1)
        // 前の文節は表示どおりに渡す
        r = rig("asuhakaiginosi")
        r.isSlow = true
        r.pause()
        #expect(asked(r) == [.init(reading: "あすはかいぎのし", left: "", typed: "かいぎのし", before: "明日は", past: [])])
    }

    @Test func staysQuiet() {
        for prepare in [
            { $0.s.options.predicts = false }, { $0.key(.backspace) }, { $0.type(".") }, { $0.key(.space) },
            { $0.key(.escape) },
        ] as [(inout Rig) -> Void] {
            var r = rig()
            prepare(&r)
            r.isSlow = true
            r.pause()
            #expect(asked(r).isEmpty)
        }
    }

    @Test func joinsTheWindowOnlyBeforeItOpens() {
        var r = rig()
        r.pause()
        #expect(r.rows == ["懐疑の", "会議の資料を"])
        // 表示後に届いた予測では、行を動かさない
        r = rig()
        r.isSlow = true
        r.pause()
        let late = r.pending.filter { if case .predict = $0 { true } else { false } }
        r.pending.removeAll { late.contains($0) }
        r.answer()
        #expect(r.rows == ["懐疑の"])
        r.isSlow = false
        late.forEach { r.reply($0) }
        #expect(r.rows == ["懐疑の"])
        // サジェストウィンドウが無ければ、遅れても出す
        r = Rig("資料/しりょう を 送り/おくり ます")
        r.predicts = { _ in [Choice(Rig.words("資料/しりょう を 送り/おくり ます"))] }
        r.type("siryouwo")
        r.isSlow = true
        r.pause()
        let last = r.pending.filter { if case .predict = $0 { true } else { false } }
        r.pending.removeAll { last.contains($0) }
        r.answer()
        #expect(r.s.popup == nil)
        r.isSlow = false
        last.forEach { r.reply($0) }
        #expect(r.rows == ["資料を送ります"])
        // 続きの入力後に届いた予測は使わない
        r = rig()
        r.isSlow = true
        r.pause()
        r.type("s")
        r.isSlow = false
        r.answer()
        #expect(r.s.popup == nil)
    }

    @Test func asksWhenTheConversionArrives() {
        var r = rig("")
        r.isSlow = true
        r.type("kaigino")
        r.pause()
        #expect(asked(r).isEmpty)
        r.answer()
        #expect(r.rows == ["懐疑の", "会議の資料を"])
    }

    /// 「そんあ」から「そんな」に読みが変わったら、前の予測を使わずに依頼し直す
    @Test func followsTheChosenReading() {
        var r = Rig("そんな 話/はなし")
        r.isSlow = true
        r.type("sonna")
        r.answer()
        r.pause()
        #expect(asked(r).map(\.reading) == ["そんな"])
        #expect(asked(r).map(\.typed) == ["そんな"])
        func reply(_ reading: String, _ r: inout Rig) {
            r.run(
                r.s.converted(
                    Conversion(
                        reading: reading, candidates: [Candidate(words: [Word(reading, reading)], score: 0)], stats: nil
                    ), asked: "そんあ", left: ""))
        }
        r = Rig()
        r.isSlow = true
        r.type("sonna")
        r.pending = []
        reply("そんあ", &r)
        r.pause()
        let old = asked(r)[0]
        #expect(old.reading == "そんあ")
        r.pending = []
        reply("そんな", &r)
        #expect(asked(r).map(\.reading) == ["そんな"])
        let new = asked(r)[0]
        r.run(r.s.predicted([Choice("そんあこと", "そんあこと")], for: old))
        #expect(r.s.popup == nil)
        r.run(r.s.predicted([Choice("そんなこと", "そんなこと")], for: new))
        #expect(r.rows == ["そんなこと"])
    }

    /// 登録語の読みで始まる長い語が予測されても、登録語を先に出す
    @Test func registeredWordsComeFirst() {
        var r = Rig("夜露/よろ", ["よろ": ["よろしくお願いします"]])
        r.hints["よろ"] = [Rig.hint(.registered, "よろしくお願いします/よろ")]
        r.predicts = { _ in [Choice(Rig.words("よろしく"))] }
        r.type("yoro")
        r.pause()
        #expect(r.rows.first == "よろしくお願いします", "\(r.rows)")
        #expect(r.rows.contains("よろしく"), "\(r.rows)")
    }

    /// 開始位置が同じなら不確かな箇所の候補と一緒に出し、語の途中では予測を先にする
    @Test func sharesTheWindowWithTheDoubt() {
        func rig(_ typed: String, _ now: String, _ other: String) -> Rig {
            var r = Rig(now)
            r.others[Rig.words(now).reading] = [Rig.words(other)]
            r.predicts = { _ in [Choice(Rig.words("会議/かいぎ 資料/しりょう を"))] }
            r.type(typed)
            r.pause()
            return r
        }
        #expect(rig("kaigi", "会議/かいぎ", "懐疑/かいぎ").rows == ["懐疑", "会議資料を"])
        var r = rig("kaigisi", "会議/かいぎ 氏/し", "会議/かいぎ 市/し")
        #expect(r.rows == ["会議資料を", "会議市"])
        r.key(.space)
        #expect(r.shown == "[会議資料を]")
        #expect(r.s.reading == "かいぎしりょうを")
        // esc なら選択前の文に戻り、確定すれば表示どおりに入って学習の読みも合う
        var undone = r
        undone.key(.escape)
        #expect(undone.shown == "会議氏")
        #expect(undone.s.reading == "かいぎし")
        #expect(undone.s.popup == nil)
        r.eisu()
        #expect(r.inserted == ["会議資料を"])
        #expect(
            r.learned == [
                [
                    Learned("会議", "かいぎ", isChosen: false), Learned("資料", "しりょう", isChosen: false),
                    Learned("を", "を", isChosen: false),
                ]
            ])
    }

    /// 英語まじりの場合は、以前に確定した文の続きが合うかだけを確かめる
    @Test func asksAboutThePastWhenMixed() {
        var r = Rig("")
        r.english = ["github": "GitHub"]
        r.s.phrases.add([
            Learned("GitHub", "github", isChosen: false), Learned("の", "の", isChosen: false),
            Learned("画面", "がめん", isChosen: false), Learned("を", "を", isChosen: false),
        ])
        r.type("githubno")
        r.isSlow = true
        r.pause()
        #expect(asked(r).map(\.reading) == [""])
        #expect(asked(r).map(\.left) == ["GitHubの"])
        #expect(asked(r).first?.past.map(\.text) == ["GitHubの画面を"])
        // 届く前に文節を選び始めたら使わず、esc で戻っても表示しない
        let q = asked(r)[0]
        r.pending = []
        r.key(.space)
        r.answer()
        #expect(r.shown.contains("["))
        r.run(r.s.predicted(q.past, for: q))
        r.key(.escape)
        #expect(r.s.popup == nil)
    }
}
