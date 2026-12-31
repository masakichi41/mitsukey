import Foundation
import MitsukeyTestSupport
import Testing

@testable import MitsukeyCore

/// 変換エンジンの応答が遅い、届かない、食い違う場合の動作
@Suite struct Robustness {
    @Test func keysAreKeptInOrderWhileWaiting() {
        var r = Rig(park, parkLists)
        r.others["きょうは"] = []
        r.isSlow = true
        r.type("kyouha")
        r.key(.space)
        #expect(r.s.isWaiting)
        r.type("ko")
        #expect(r.shown == "きょうは")
        r.isSlow = false
        r.answer()
        #expect(!r.s.isWaiting)
        #expect(r.shown == "今日はこ")
        #expect(r.inserted == [])
    }

    @Test func eisuWhileWaitingKeepsQueuedKeys() {
        var r = Rig(park, parkLists)
        r.isSlow = true
        r.type("kyouha")
        r.key(.space)
        r.type("ko")
        r.eisu()
        #expect(r.inserted.joined() == "きょうはこ")
        #expect(r.s.isEmpty)
    }

    @Test func unansweredRequestsAreAskedAgain() {
        var r = Rig(park, parkLists)
        r.isSlow = true
        r.type("kyouha")
        for e in r.pending { r.s.unanswered(e) }
        r.pending = []
        let again = r.s.prepareToCommit()
        #expect(again.effects == [.convert(reading: "きょうは", left: "", isAhead: false)])
        r.run(again.effects)
        r.answer()
        r.eisu()
        #expect(r.inserted == ["今日は"])
    }

    @Test func lateContextReconverts() {
        var r = Rig(park, parkLists)
        r.isSlow = true
        r.type("kyouha")
        r.run(r.s.setContext("昨日は雨。"))
        #expect(r.pending.last == .convert(reading: "きょうは", left: "昨日は雨。", isAhead: false))
        r.answer()
        #expect(r.shown == "今日は")
    }

    /// return がアプリに渡ったら、文が終わったとみなして文脈に「。」を足す
    @Test func typedTextStaysAsContext() {
        var r = Rig(park, parkLists)
        r.type("kyouha")
        r.eisu()
        #expect(r.s.context == "今日は")
        r.key(.space)
        r.key(.shiftSpace)
        #expect(r.s.context == "今日は\u{3000} ")
        r.key(.backspace)
        r.key(.backspace)
        #expect(r.s.context == "今日は")
        let isTaken = [r.key(.enter), r.key(.enter)]
        #expect(isTaken == [false, false])
        #expect(r.s.context == "今日は。")
        r.keys(.backspace, .backspace)
        #expect(r.s.context == "今日は。")
        // 前の文を読めないターミナルでは空が返る
        r.run(r.s.setContext(""))
        #expect(r.s.context == "今日は。")
        r.isSlow = true
        r.type("kyouha")
        #expect(r.pending.last == .convert(reading: "きょうは", left: "今日は。", isAhead: false))
    }

    /// 変換エンジンが1語で返す「という」などは途中で文節が切れるが、文字が失われないこと
    @Test(arguments: [
        ("今日/きょう は テスト/てすと という/という 言葉/ことば の 意味/いみ を 調べ/しらべ まし た", "kyouhatesutotoiukotobanoimiwosirabemasita"),
        ("今日/きょう の 会議/かいぎ について/について 資料/しりょう を 作り/つくり まし た", "kyounokaiginituitesiryouwotukurimasita"),
        ("それ は 問題/もんだい ではない/ではない と 思い/おもい ます", "sorehamondaidehanaitoomoimasu"),
    ]) func clausesCutInsideWords(_ sentence: String, _ keys: String) {
        var r = Rig(sentence)
        var typed = RomajiBuffer()
        let words = sentence.split(separator: " ").map { $0.split(separator: "/") }
        func kana(_ s: String) -> String { words.reduce(s) { $0.replacingOccurrences(of: $1[0], with: $1.last!) } }
        for c in keys {
            r.type(String(c))
            typed.insert(c)
            // ローマ字の途中でも、どのキーでも落ちないこと
            func committed(_ keys: Key...) -> String {
                var x = r
                if keys.isEmpty { x.pause() }
                for k in keys.isEmpty ? [.space] : keys { x.key(k) }
                x.eisu()
                return kana(x.inserted.joined())
            }
            let after = [Key.enter, .left, .escape, .backspace, .space].map { committed($0) }
            let paused = committed()
            guard typed.pending.isEmpty else { continue }
            #expect(Array(after.prefix(3)) == [typed.kana, typed.kana, typed.kana], "\(typed.kana)")
            #expect(after[3] == String(typed.kana.dropLast()), "\(typed.kana)")
            // 台本に無い読みはカタカナになる
            #expect(after[4].hiragana == typed.kana, "\(typed.kana)")
            #expect(paused.hiragana == typed.kana, "\(typed.kana)")
        }
    }

    /// 文脈が変わると、確定時に再変換されて表示と違う文字になる
    @Test func contextStaysWhileTyping() {
        let long = "今日/きょう は いい 天気/てんき な ので 友達/ともだち と 公園/こうえん で 遊ぶ/あそぶ"
        var r = Rig(long, parkLists)
        r.run(r.s.setContext(String(repeating: "前の文。", count: 10)))
        r.type("kyouhaiitennkinanodetomodatitokouenndeasobu")
        #expect(!r.inserted.isEmpty)
        let isReady = r.s.prepareToCommit()
        #expect(isReady.isReady && isReady.effects.isEmpty)
        r.eisu()
        #expect(r.s.context.count == 40)
    }

    /// 「n」だけなら n のまま、「ほn」なら「ほん」にする
    @Test func loneNStaysAsTyped() {
        for ends: (inout Rig) -> Void in [
            { $0.key(.enter) }, { $0.eisu() },
            {
                $0.pause()
                $0.key(.enter)
            },
        ] {
            var r = Rig()
            r.type("n")
            #expect(r.s.preedit.text == "n")
            ends(&r)
            #expect(r.inserted == ["n"])
            #expect(!r.learned.flatMap { $0 }.contains { $0.reading == "ん" })
            var h = Rig()
            h.type("ho")
            h.type("n")
            ends(&h)
            #expect(h.inserted == ["ほん"])
        }
        var nn = Rig()
        nn.type("nn")
        nn.key(.enter)
        #expect(nn.inserted == ["ん"])
    }

    @Test func waitGivesUp() {
        var r = Rig(park, parkLists)
        r.isSlow = true
        r.type("kyouha")
        r.key(.space)
        r.type("ko")
        r.expireWait()
        #expect(!r.s.isWaiting)
        #expect(r.shown == "きょうはこ")
        // 1つ目の応答の後に文全体の変換を待つ場合も、上限が効く
        var q = Rig("今日/きょう は 友達/ともだち と 公園/こうえん に 行く/いく")
        q.type("kyouhatomodatitokouennni")
        q.isSlow = true
        q.type("iku")
        q.key(.space)
        q.type("ka")
        while q.s.isWaiting, !q.pending.isEmpty, case .convert(let reading, _, _, _) = q.pending[0],
            !reading.hasPrefix("きょうは")
        { q.reply(q.pending.removeFirst()) }
        #expect(q.s.isWaiting)
        q.pending = []
        q.expireWait()
        #expect(!q.s.isWaiting)
        #expect(q.s.preedit.text.hasSuffix("か"))
    }

    /// 待ち時間の上限を過ぎて処理を進めた場合だけ数える
    @Test func countsWhatWasMissed() {
        var r = Rig("会議/かいぎ", ["かいぎ": ["会議"]])
        r.type("kaigi")
        r.key(.space)
        #expect(r.s.missed == 0)
        r = Rig("会議/かいぎ", ["かいぎ": ["会議"]])
        r.isSlow = true
        r.type("kaigi")
        r.key(.space)
        #expect(r.s.isWaiting && r.s.missed == 0)
        r.expireWait()
        #expect(r.s.missed == 1)
        // 変換結果が届いた後にタイマーが発火しても数えない
        r = Rig("会議/かいぎ", ["かいぎ": ["会議"]])
        r.isSlow = true
        r.type("kaigi")
        r.key(.space)
        r.answer()
        r.expireWait()
        #expect(r.s.missed == 0)
    }

    @Test func staleResultsAreIgnored() {
        var r = Rig(park, parkLists)
        r.isSlow = true
        r.type("kyouha")
        let old = r.pending
        r.key(.escape)
        r.key(.escape)
        r.type("asita")
        old.forEach { r.reply($0) }
        #expect(r.shown == "あした")
        r.run(
            r.s.converted(
                Conversion(reading: "あした", candidates: [Candidate(words: [Word("明日", "あした")], score: 0)], stats: nil),
                left: "ちがう"))
        #expect(r.shown == "あした")
    }

    @Test func mismatchedReadingFallsBackToKana() {
        var r = Rig()
        r.isSlow = true
        r.type("asita")
        r.run(
            r.s.converted(
                Conversion(reading: "あした", candidates: [Candidate(words: [Word("今日", "きょう")], score: 0)], stats: nil),
                left: ""))
        #expect(r.shown == "あした")
    }

    /// 変換の遅延、順番の入れ替わり、応答なしのどれでも、入力した文字が失われないこと
    @Test func typedKanaIsNeverLost() {
        let syllables = "a i u e o ka ki ku shi sya tta kkyo nn n' ha wo ni mu ryo - , . ga ji tu".split(separator: " ")
            .map(String.init)
        let moves: [Key] = [
            .space, .space, .shiftSpace, .enter, .tab, .left, .right, .up, .down, .shiftLeft, .shiftRight, .home, .end,
            .pageDown, .script(.katakana), .script(.hiragana),
        ]
        var dice = Dice(seed: 11)
        for round in 0..<600 {
            // カタカナにするだけの変換なら、ひらがなに戻して入力と比べられる
            var r = Rig()
            r.isKatakana = true
            r.isSlow = round % 4 != 0
            r.english = ["issue": "issue", "google": "Google"]
            let hasEnglish = round % 3 == 0
            var typed = RomajiBuffer()
            func check(_ what: String) {
                let now = (r.text + r.s.preedit.text).filter { $0 != "\u{3000}" && $0 != " " }
                    .lowercased().replacingOccurrences(of: "google", with: "ごおgぇ").replacingOccurrences(
                        of: "issue", with: "いっすえ"
                    ).typedBack
                if now != typed.kana + typed.pending {
                    Issue.record("\(round): \(what)\n  打った字 \(typed.kana + typed.pending)\n  いまの字 \(now)")
                }
            }
            for _ in 0..<50 {
                switch dice.roll(14) {
                case 0...6:
                    let t =
                        hasEnglish && typed.pending.isEmpty && dice.roll(5) == 0
                        ? ["issue", "google"][dice.roll(2)] : syllables[dice.roll(syllables.count)]
                    r.type(t)
                    t.forEach { typed.insert($0) }
                case 7...9:
                    // 未完成の子音は「ん」に変わることがあるため、母音を足してから操作する
                    if !typed.pending.isEmpty {
                        r.type("a")
                        typed.insert("a")
                    }
                    r.key(moves[dice.roll(moves.count)])
                case 10: r.pause()
                case 11: r.shuffleAndDrop { dice.roll($0) }
                case 12: r.expireWait()
                default:
                    if !typed.pending.isEmpty {
                        r.type("a")
                        typed.insert("a")
                    }
                    // 再変換は、直前に確定した文の直後にカーソルがある場合だけ（実際の動作と同じ）
                    if dice.roll(3) == 0 {
                        r.eisu()
                    } else if dice.roll(3) == 0, let t = r.s.lastText, r.text.hasSuffix(t) {
                        r.run(r.s.reconvertLast())
                    }
                }
                // 待機中のキー入力は表示に反映されないため、待機が終わってから比べる
                if !r.s.isWaiting { check("途中") }
            }
            if !typed.pending.isEmpty {
                r.type("a")
                typed.insert("a")
            }
            r.eisu()
            check("最後")
            #expect(r.s.isEmpty)
        }
    }

    @Test func randomKeysNeverBreak() {
        var dice = Dice(seed: 7)
        let others: [Key] = [
            .space, .shiftSpace, .enter, .tab, .escape, .backspace, .delete, .left, .right, .up, .down, .shiftLeft,
            .shiftRight, .pageUp, .pageDown, .home, .end, .script(.katakana), .script(.roman), .script(.hiragana),
            .shiftTap, .option("[", shift: false), .keypad("1"),
        ]
        for _ in 0..<300 {
            var r = Rig(park, parkLists)
            r.isSlow = dice.roll(3) == 0
            for _ in 0..<60 {
                switch dice.roll(12) {
                case 0...6:
                    r.type(
                        String(
                            "aiueokstnhmyrwgAG1.,"[String.Index(utf16Offset: dice.roll(20), in: "aiueokstnhmyrwgAG1.,")]
                        ))
                case 7...8: r.key(others[dice.roll(others.count)])
                case 9: r.pause()
                case 10:
                    r.answer()
                    if dice.roll(4) == 0 { r.expireWait() }
                default: if dice.roll(6) == 0 { r.eisu() } else if dice.roll(6) == 0 { r.run(r.s.reconvertLast()) }
                }
                let p = r.s.preedit
                let n = p.text.utf16.count
                #expect(p.selection.lowerBound >= 0 && p.selection.upperBound <= n)
                if let u = r.s.popup { #expect(!u.rows.isEmpty && u.offset <= n && (u.selected ?? 0) < u.rows.count) }
                #expect(r.s.isEmpty == p.text.isEmpty)
            }
        }
    }
}
