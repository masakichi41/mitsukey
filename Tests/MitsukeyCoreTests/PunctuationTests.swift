import Foundation
import Testing

@testable import MitsukeyCore
@testable import MitsukeyLink

/// 内部では「、。」のまま扱い、表示と確定する文字だけを変える
@Suite struct PunctuationTests {
    private func rig(_ kind: Punctuation, _ sentence: String = "今日/きょう は 、 雨/あめ 。", _ lists: [String: [String]] = [:])
        -> Rig
    {
        var r = Rig(sentence, lists)
        r.s.options.punctuation = kind
        return r
    }

    /// rawValue は Apple の設定値と同じ
    @Test func typesTheChosenMarks() {
        #expect(
            Punctuation.allCases.map(\.rawValue) == [0, 1, 2, 3]
                && Punctuation.allCases.map(\.marks) == ["、。", "，。", "、．", "，．"])
        for kind in Punctuation.allCases {
            var r = rig(kind)
            r.type("kyouha,ame.")
            let m = Array(kind.marks)
            #expect(r.shown == "今日は\(m[0])雨\(m[1])")
            r.eisu()
            #expect(r.text == "今日は\(m[0])雨\(m[1])" && r.s.lastText == r.text)
            // 再変換しても、クライアントにある文字と同じ
            r.run(r.s.reconvertLast())
            #expect(r.shown.replacing(/[\[\]|]/, with: "") == "今日は\(m[0])雨\(m[1])")
        }
    }

    @Test func leavesNumbersAlone() {
        var r = rig(.both, "3.5/3.5 、")
        r.type("3.5,")
        #expect(r.shown == "3.5，")
        #expect(Punctuation.both.read("約３．５，それ．") == "約３．５、それ。" && Punctuation.standard.read("あ，") == "あ，")
    }

    /// クライアントに元からあった句読点は変えない
    @Test func keepsWhatWasThere() {
        let words = [Word("雨", "あめ"), Word("、", "、"), Word("雪", "ゆき"), Word("，", "，")]
        var r = rig(.both, "雨/あめ 、 雪/ゆき 、")
        r.text = "雨、雪，"
        r.run(r.s.reconvert(words, left: ""))
        #expect(r.s.preedit.text == "雨、雪，")
        // 学習には「、。」で記録する
        var learned: [Learned] = []
        for case .learn(let w) in r.s.commitAll() { learned += w }
        #expect(learned.map(\.surface).joined() == "雨、雪、")
    }

    @Test func offersTheOtherMark() {
        var r = rig(.comma, "、", ["、": ["、", "，", "､"]])
        r.type(",")
        r.keys(.space, .space)
        #expect(r.rows.first == "，" && r.rows.contains("、") && Set(r.rows).count == r.rows.count)
    }

    private func registered(_ sentence: String, _ lists: [String: [String]] = [:], _ words: (String, String)...) -> Rig
    {
        var r = rig(.both, sentence, lists)
        r.s.options.use(words.map { UserWord($0.0, $0.1)! })
        return r
    }

    /// 登録語の句読点は登録どおりにし、入力した句読点だけを選んだ種類にする
    @Test func registeredWordsKeepTheirMarks() {
        // 入力途中の変換に出る語
        var r = registered("ミツ、/みつき は 雨/あめ 。", ["みつき": ["ミツ、", "蜜"]], ("みつき", "ミツ、"))
        r.type("mitukihaame.")
        #expect(r.shown == "ミツ、は雨．")
        r.eisu()
        #expect(
            r.text == "ミツ、は雨．" && r.s.lastText == r.text
                && r.learned.flatMap(\.self).map(\.surface).joined() == "ミツ、は雨。")
        r.run(r.s.reconvertLast())
        #expect(r.s.preedit.text == "ミツ、は雨．" && r.text.isEmpty)
        r.key(.space)
        #expect(r.shown == "[蜜]|は雨．")
        r.key(.up)
        #expect(r.shown == "[ミツ、]|は雨．")
        // 候補にだけ出す語を選び、続きを入力する場合
        r = registered("夜露/よろ 。", ["よろ": ["よろしくお願いします。", "夜露"]], ("よろ", "よろしくお願いします。"))
        r.type("yoro")
        r.pause()
        #expect(r.rows == ["よろしくお願いします。"])
        r.key(.space)
        r.type(".")
        r.eisu()
        #expect(r.text == "よろしくお願いします。．")
        // 同じ文を、登録語を使わずに入力した場合
        r = registered("よろしく お願い/おねがい し ます 。", [:], ("よろ", "よろしくお願いします。"))
        r.type("yorosikuonegaisimasu.")
        #expect(r.shown == "よろしくお願いします．")
        // 変換エンジンに渡す文脈に、内部の目印（私用領域の文字）を含めない
        r = registered("ミツ、/みつき 蜜/みつ", [:], ("みつき", "ミツ、"))
        r.isSlow = false
        r.type("mituki")
        r.key(.space)
        r.key(.enter)
        r.isSlow = true
        r.type("mitu")
        #expect(r.s.context.isEmpty || !r.s.context.unicodeScalars.contains { (0xE000...0xF8FF).contains($0.value) })
    }

    /// 種類を途中で変えても、内部の目印（私用領域の文字）を外に出さない
    @Test func switchingKindsLeaksNothing() {
        for next in Punctuation.allCases {
            var r = registered("ミツ、/みつき は 雨/あめ 。", ["みつき": ["ミツ、", "蜜"]], ("みつき", "ミツ、"))
            func isClean(_ s: String) -> Bool { !s.unicodeScalars.contains { (0xE000...0xF8FF).contains($0.value) } }
            r.type("mitukihaame.")
            r.s.options.punctuation = next
            #expect(r.shown == "ミツ、は雨" + (next == .standard || next == .comma ? "。" : "．"))
            r.key(.space)
            #expect(isClean(r.shown) && r.rows.allSatisfy(isClean))
            r.key(.up)
            r.eisu()
            #expect(isClean(r.text) && isClean(r.s.lastText ?? ""), "\(next) \(r.text)")
            r.s.options.punctuation = .standard
            #expect(isClean(r.s.lastText ?? ""))
            r.run(r.s.reconvertLast())
            #expect(isClean(r.s.preedit.text))
        }
    }

    /// つづりで登録した語と、文節の区切りで分かれる語
    @Test func registeredWordsInPieces() {
        var r = registered("", [:], ("mtky", "Mitsukey、"))
        r.keyWords["mtkyha"] = [KeyWord("Mitsukey、", keys: "mtky"), KeyWord("は", keys: "ha")]
        r.type("mtkyha")
        #expect(r.shown == "Mitsukey、は")
        r.eisu()
        #expect(r.text == "Mitsukey、は")
        r = registered("ご確認を、お願いします。/ごかくにんをおねがい 。", [:], ("ごかくにんをおねがい", "ご確認を、お願いします。"))
        r.type("gokakuninnwoonegai.")
        r.eisu()
        #expect(r.text == "ご確認を、お願いします。．")
        // 予測に含まれる登録語
        r = registered("明日/あした の", [:], ("みつき", "ミツ、"))
        r.predicts = { _ in [Choice(Rig.words("明日/あした の ミツ、/みつき で 、"))] }
        r.type("asitano")
        r.pause()
        #expect(r.rows == ["明日のミツ、で，"])
        r = registered("明日/あした の", [:], ("mtkk", "Mitsukey、"))
        r.predicts = { _ in [Choice(Rig.words("明日/あした の Mitsukey、/mtっk"))] }
        r.type("asitano")
        r.pause()
        #expect(r.rows == ["明日のMitsukey、"])
        // 辞書から削除した後は、通常の文字として扱う
        r = registered("明日/あした の", [:])
        r.predicts = { _ in [Choice(Rig.words("明日/あした の ミツ、/みつき"))] }
        r.type("asitano")
        r.pause()
        #expect(r.rows == ["明日のミツ，"])
    }

    /// クライアントの文を再変換するとき、候補の選択や全文再変換でも元の句読点を変えない
    @Test func reconvertingKeepsWhatWasThere() {
        let there = [Word("はい", "はい"), Word("、", "、"), Word("飴", "あめ"), Word("，", "，")]
        var r = rig(.both, "はい 、 雨/あめ 、", ["あめ": ["雨", "飴"], "はい、あめ、": ["灰、雨、", "はい、雨、"]])
        r.s.options.editsInPlace = true
        r.run(r.s.reconvert(there, left: "それは，"))
        #expect(r.s.preedit.text == "はい、飴，" && r.s.context == "それは、")
        r.keys(.right, .right, .space)
        #expect(r.shown == "はい、|[雨]|，")
        r.key(.whole)
        r.key(.space)
        #expect(r.s.preedit.text == "灰、雨，" || r.s.preedit.text == "はい、雨，", "\(r.shown) \(r.visible)")
        // 確定した後の入力は、選んだ種類になる
        r.eisu()
        r.type(",")
        #expect(r.s.preedit.text == "，")
        // 句読点の候補に、同じ表示の行を重複させない
        r = rig(.both, "はい 、", ["、": ["、", ",", "､", "，"]])
        r.type("hai,")
        r.key(.space)
        r.key(.right)
        r.key(.space)
        let below = r.s.popup.map { $0.rows.dropFirst($0.first).map(\.text) } ?? []
        #expect(below.contains("、") && Set(below).count == below.count, "\(r.shown) \(below)")
    }

    /// 未保存の項目は Apple の初期値（数字は全角、句読点は「、。」）、設定自体が無ければ半角にする
    @Test func followsApple() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mitsukey-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let own = try #require(UserDefaults(suiteName: folder.appendingPathComponent("own").path))
        let apple = try #require(UserDefaults(suiteName: folder.appendingPathComponent("apple").path))
        func now() -> (Bool, Punctuation) {
            let m = Marks(own, apple: apple)
            return (m.fullWidthDigits, m.punctuation)
        }
        #expect(now() == (false, .standard))
        apple.set(1, forKey: "JIMPrefVersionKey")
        #expect(now() == (true, .standard))
        // 旧バージョンから移行した場合は false が書き込まれ、半角と「、。」のまま
        own.set(false, forKey: Switch.digitsFromApple.key)
        own.set(false, forKey: Switch.punctuationFromApple.key)
        #expect(now() == (false, .standard))
        own.set(3, forKey: Punctuation.key)
        #expect(now() == (false, .both))
        own.set(true, forKey: Switch.digitsFromApple.key)
        own.set(true, forKey: Switch.punctuationFromApple.key)
        #expect(now() == (true, .standard))
        apple.set(false, forKey: AppleInput.digitsKey)
        apple.set(1, forKey: AppleInput.punctuationKey)
        #expect(now() == (false, .comma))
        // 未知の値は標準の句読点にする
        apple.set(9, forKey: AppleInput.punctuationKey)
        #expect(now() == (false, .standard))
        // 句読点だけ独自の設定にした場合
        own.set(false, forKey: Switch.punctuationFromApple.key)
        #expect(now() == (false, .both))
    }
}
