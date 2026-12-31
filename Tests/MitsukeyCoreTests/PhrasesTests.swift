import Foundation
import Testing

@testable import MitsukeyCore

/// 書式: 来週/らいしゅう の
private func learned(_ s: String) -> [Learned] {
    s.split(separator: " ").map { w in
        let p = w.split(separator: "/").map(String.init)
        return Learned(p[0], p.last!, isChosen: false)
    }
}
private let meeting = learned("明日/あした の 会議/かいぎ の 資料/しりょう を 送り/おくり ます")
private func phrases(_ all: [Learned]...) -> Phrases {
    var p = Phrases()
    all.forEach { p.add($0) }
    return p
}

/// 以前に確定した文からの予測
@Suite struct Predicting {
    private func surfaces(_ p: Phrases, _ typed: String, limit: Int = 9) -> [String] {
        p.continuing(typed, limit: limit).map(\.surface)
    }

    @Test func offersNextClauseThenThree() {
        let p = phrases(meeting)
        #expect(surfaces(p, "かいぎの") == ["会議の資料を", "会議の資料を送ります"])
        #expect(surfaces(p, "かいぎのし") == ["会議の資料を", "会議の資料を送ります"])
        #expect(surfaces(p, "あしたの") == ["明日の会議の", "明日の会議の資料を"])
        // 入力し終えた文、途中から違う文、文節の途中からは出さない
        #expect(surfaces(p, "しりょうをおくります").isEmpty)
        #expect(surfaces(p, "かいぎは").isEmpty)
        #expect(surfaces(p, "いぎのしりょう").isEmpty)
    }

    /// 1文字だけ足す候補は出さず、その次の文節まで含める
    @Test func skipsTheObvious() {
        #expect(surfaces(phrases(meeting), "かいぎ").isEmpty)
        let p = phrases(learned("先日/せんじつ は 会社/かいしゃ に 行き/いき ました"))
        #expect(surfaces(p, "せんじつ") == ["先日は会社に", "先日は会社に行きました"])
        #expect(surfaces(p, "かいしゃにいきまし").isEmpty)
    }

    /// 句読点の先と、変換されなかった部分の先は続きとみなさない
    @Test func doesNotCrossBreaks() {
        let p = phrases(learned("分かり/わかり ました 、 確認/かくにん し ます 。"))
        #expect(surfaces(p, "わかりま") == ["分かりました"])
        #expect(surfaces(p, "かくにん") == ["確認します"])
        var words = meeting
        words[4].isConverted = false
        #expect(surfaces(phrases(words), "かいぎの").isEmpty)
        #expect(surfaces(phrases(words), "あしたの") == ["明日の会議の"])
    }

    /// 使用回数の多い順、同数なら新しい順
    @Test func frequentComesFirst() {
        let a = learned("確認/かくにん し ます")
        let b = learned("確認/かくにん し て ください")
        #expect(surfaces(phrases(a, b), "かくにん") == ["確認して", "確認してください", "確認します"])
        #expect(surfaces(phrases(b, a), "かくにん") == ["確認します", "確認して", "確認してください"])
        #expect(surfaces(phrases(a, a, b), "かくにん") == ["確認します", "確認して", "確認してください"])
    }

    /// 「してください」のような文末の定型からは予測せず、そこで終わることの多い文にも出さない
    @Test func staysQuietAtSentenceEnds() {
        let a = learned("確認/かくにん し て ください")
        let b = learned("確認/かくにん し て ください ね と 言っ/いっ た")
        #expect(surfaces(phrases(b), "してくださ").isEmpty)
        #expect(!surfaces(phrases(b), "かくにんしてください").isEmpty)
        #expect(surfaces(phrases(a, b), "かくにんしてください").isEmpty)
        #expect(!surfaces(phrases(a, b, b), "かくにんしてください").isEmpty)
    }

    @Test func forgetsTheOldest() {
        var p = phrases(meeting)
        for i in 0..<Phrases.maximumCount { p.add([Learned("第\(i)回の件", "だい\(i)かいのけん", isChosen: false)]) }
        #expect(p.all.count == Phrases.maximumCount && surfaces(p, "あしたの").isEmpty)
    }

    @Test func survivesSaving() {
        let p = phrases(meeting, learned("GitHub/github を 見る/みる"))
        #expect(Phrases(utf8: p.text.utf8) == p)
        #expect(Phrases(utf8: "表記だけ\n\n".utf8).all.isEmpty)
        #expect(phrases([Learned("改行\nの後", "かいぎょうのあと", isChosen: false)]).all.isEmpty)
    }

    // MARK: サジェストウィンドウでの選択

    private func rig(_ typed: String = "kaigino") -> Rig {
        var r = Rig("明日/あす は 会議/かいぎ の 資料/しりょう を と", ["かいぎの": ["会議の", "懐疑の", "海技の", "開議の"]])
        r.s.phrases = phrases(meeting)
        r.type(typed)
        r.pause()
        return r
    }

    @Test func comesAfterAlternatives() {
        var r = rig()
        #expect(r.rows == ["懐疑の", "海技の", "会議の資料を", "会議の資料を送ります"])
        r.key(.space)
        #expect(r.shown == "[懐疑の]")
        r.keys(.space, .space)
        #expect(r.shown == "[会議の資料を]")
        #expect(r.caret == 0..<6)
    }

    /// 語の途中での停止時は同音の候補が役に立たないため、予測を先に出す
    @Test func comesFirstInsideWord() {
        func rows(_ typed: String, _ sentence: String, _ same: [String], _ past: String, isHalfTyped: Bool = false)
            -> [String]
        {
            var r = Rig(sentence, [typed: same])
            r.s.phrases = phrases(learned(past))
            r.isHalfTyped = isHalfTyped
            r.gap = isHalfTyped ? 9 : 0
            RomajiBuffer(spelling: typed).typed.forEach { r.key(.char($0)) }
            r.pause()
            return r.rows
        }
        // 入力途中の「し」は変換の候補を出さず、予測だけになる
        #expect(
            rows("かいぎのし", "会議/かいぎ の 資料/しりょう を", ["会議の市", "会議の紙"], "会議/かいぎ の 資料/しりょう を 送り/おくり ます", isHalfTyped: true)
                == ["会議の資料を", "会議の資料を送ります"])
        #expect(rows("かくにんし", "確認/かくにん し ます", ["確認市", "確認氏"], "確認/かくにん し ます", isHalfTyped: true) == ["確認します"])
        // 語の入力を終えた時点では、同音語を選ぶことが多いため先に出す
        #expect(rows("ありがとう", "", ["有難う", "有り難う"], "ありがとう ございます") == ["有難う", "有り難う", "ありがとうございます"])
        #expect(
            rows("せんじつ", "先日/せんじつ は", ["千日", "選日"], "先日/せんじつ は 会社/かいしゃ に 行き/いき ました") == [
                "千日", "選日", "先日は会社に", "先日は会社に行きました",
            ])
    }

    /// 最後の文節だけからは予測しない
    @Test func looksUpTheLastTwoClauses() {
        var r = rig("asuhakaiginosiryouwo")
        #expect(r.rows.last == "会議の資料を送ります")
        #expect(r.s.popup?.offset == 3)
        #expect(!rig("asuhakaigino").rows.contains { $0.contains("資料") })
        // 入力途中の子音がある間は、予測が合うか判断できないため出さない
        #expect(!rig("kaiginok").rows.contains { $0.contains("資料") })
        // 予測をオフにした場合
        r = rig()
        r.key(.backspace)
        r.type("no")
        r.s.options.predicts = false
        r.pause()
        #expect(!r.rows.contains { $0.contains("資料") })
    }

    @Test func escapeReturnsToTypedText() {
        var r = rig()
        r.keys(.tab, .tab, .tab, .escape)
        #expect(r.shown == "会議の")
        r.key(.escape)
        #expect(r.shown == "かいぎの")
        r.key(.escape)
        #expect(r.s.isEmpty)
    }

    @Test func typingOnAcceptsThePrediction() {
        var r = rig()
        r.keys(.tab, .tab, .tab)
        r.type("to")
        #expect(r.shown == "会議の資料をと")
        r.key(.escape)
        #expect(r.shown == "かいぎのしりょうをと")
        r.key(.escape)
        #expect(r.s.isEmpty)
    }

    @Test func upReturnsToWhatWasTyped() {
        var r = rig()
        r.keys(.tab, .tab, .tab)
        #expect(r.visible == ["懐疑の", "海技の", "*会議の資料を", "会議の資料を送ります"])
        #expect(r.s.reading == "かいぎのしりょうを")
        r.keys(.up, .up, .up)
        #expect(r.visible == ["かいぎの", "*会議の", "懐疑の", "海技の", "会議の資料を"])
        #expect(r.s.reading == "かいぎの")
        var d = r
        d.key(.backspace)
        #expect(d.shown == "かいぎ")
        r.eisu()
        #expect(r.inserted == ["会議の"])
        // 番号で予測を選んだ後の矢印キーでも、予測の分まで入力したことになる
        var n = rig()
        for _ in 0..<5 { n.key(.space) }
        #expect(n.s.popup?.isFull == true)
        n.key(.char("3"))
        #expect(n.shown == "[会議の資料を]")
        #expect(n.s.popup == nil)
        n.keys(.left, .backspace)
        #expect(n.shown == "かいぎのしりょう")
    }

    /// esc 以外のキーでは、予測の分まで入力したものとして扱う
    @Test func otherKeysAcceptThePrediction() {
        var r = rig()
        r.keys(.tab, .tab, .tab)
        var d = r
        d.key(.backspace)
        #expect(d.shown == "かいぎのしりょう")
        d.key(.backspace)
        #expect(d.shown == "かいぎのしりょ")
        // 矢印キーは、移動先が無くても候補を閉じる
        var l = r
        l.key(.left)
        #expect(l.shown == "[会議の資料を]")
        #expect(l.s.popup == nil)
        l.key(.left)
        #expect(l.s.popup == nil)
        l.key(.escape)
        #expect(l.shown == "会議の")
        var e = r
        e.key(.enter)
        e.type("to")
        #expect(e.shown == "会議の資料をと")
        // 区切りの変更と文字種の変換は、入力した読みに対して行う
        var s = r
        s.key(.shiftLeft)
        #expect(s.shown == "[会議]|の")
        var k = r
        k.key(.script(.katakana))
        #expect(k.shown == "[カイギノ]")
        // 続きを入力した後も、予測は1文節のまま
        r.type("to")
        r.keys(.left, .left)
        #expect(r.shown == "[会議の資料を]|と")
    }

    /// 読みは予測の分まで学習し、再変換でも戻せる
    @Test func commitsWholePrediction() {
        var r = rig()
        r.keys(.tab, .tab, .tab)
        r.eisu()
        #expect(r.inserted == ["会議の資料を"])
        #expect(r.learned.last?.map(\.reading).joined() == "かいぎのしりょうを")
        // 予測は選び直しとはみなさず、通常の入力と同じ語に分けて学習する
        #expect(r.learned.last == meeting[2...5].map { $0 })
        var c = rig()
        c.keys(.tab)
        c.eisu()
        #expect(c.learned.last?.allSatisfy(\.isChosen) == true)
        r.run(r.s.reconvertLast())
        r.key(.escape)
        #expect(r.shown == "かいぎのしりょうを")
    }

    @Test func predictsAfterEnglish() {
        var r = Rig()
        r.keyWords = ["githubno": [KeyWord("GitHub", keys: "github"), KeyWord("の", keys: "no")]]
        r.s.phrases = phrases(learned("GitHub/github の 画面/がめん を 見る/みる"))
        r.type("githubno")
        r.pause()
        #expect(r.rows == ["GitHubの画面を", "GitHubの画面を見る"])
        r.key(.tab)
        #expect(r.shown == "[GitHubの画面を]")
        // 予測を使わずに入力した場合と同じく、delete は最後の文節だけをかなに戻す
        var d = r
        d.key(.backspace)
        #expect(d.shown == "GitHubの|がめん")
        d.key(.backspace)
        #expect(d.shown == "GitHubの|がめ")
        d = r
        d.keys(.right, .backspace)
        #expect(d.shown == "GitHubの|がめん")
        var e = r
        e.key(.escape)
        #expect(e.s.preedit.text == "GitHubの")
        e.key(.escape)
        #expect(e.s.preedit.text == "ぎてゅbの")
        r.type("a")
        #expect(r.shown == "GitHubの画面をあ")
        r.key(.enter)
        #expect(r.learned.last?.map(\.reading).joined() == "githubのがめんをあ")
    }
}

/// 以前に確定した文は平文で保存するため、リセット時に残らないことを確かめる
@MainActor @Suite(.timeLimit(.minutes(2))) struct PhraseSaving {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mitsukey-\(UUID().uuidString)")
    private var file: URL { folder.appendingPathComponent("phrases.tsv") }
    private var saved: String? { try? String(contentsOf: file, encoding: .utf8) }
    private func mode(_ u: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: u.path))?[.posixPermissions] as? Int
    }

    private func store(delay: Double = 0.05) -> PhraseStore {
        let s = PhraseStore(delay: delay)
        s.open(file)
        return s
    }
    private var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
    private func wait(_ ok: () -> Bool) async {
        for _ in 0..<200 where !ok() { try? await Task.sleep(for: .milliseconds(10)) }
    }
    private func settle() async { try? await Task.sleep(for: .milliseconds(300)) }

    @Test func savesPrivatelyAndReads() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = store()
        s.add(meeting)
        #expect(saved == nil, "確定した瞬間には書かない")
        await wait { saved != nil }
        #expect(mode(folder) == 0o700)
        #expect(mode(file) == 0o600)
        #expect(try! FileManager.default.contentsOfDirectory(atPath: folder.path) == ["phrases.tsv"])

        // 読み込みの完了前に確定した文も、以前の文も残る
        let t = store()
        let other = learned("確認/かくにん し ます")
        t.add(other)
        await wait { t.phrases.all.count == 2 }
        #expect(t.phrases == phrases(meeting, other))
        await wait { saved == t.phrases.text }
        #expect(saved == t.phrases.text)
    }

    @Test func privateModeKeepsNothing() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = store()
        s.learns = false
        s.add(meeting)
        await settle()
        #expect(s.phrases == Phrases())
        #expect(saved == nil)
    }

    @Test func flushesBeforePrivateMode() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = store(delay: 60)
        await settle()
        s.add(meeting)
        #expect(saved == nil)
        s.learns = false
        #expect(saved == phrases(meeting).text)
        s.learns = true
        s.add(meeting)
        s.flush()
        #expect(saved == phrases(meeting, meeting).text)
    }

    @Test func savesWhileTypingGoesOn() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = store(delay: 0.1)
        await settle()
        for _ in 0..<12 {
            s.add(meeting)
            try? await Task.sleep(for: .milliseconds(30))
        }
        #expect(saved != nil)
    }

    /// 読めないファイルは上書きせずに .broken へ退避し、
    /// 保存したファイルは常に 0600 にする（root は権限の無いファイルも読める）
    @Test(.enabled(if: getuid() != 0)) func keepsWhatItCannotRead() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let junk = Data([0xFF, 0xFE, 0x00, 0x09, 0x0A, 0x80])
        try! junk.write(to: file)
        let new = file.appendingPathExtension("new")
        let broken = file.appendingPathExtension("broken")
        FileManager.default.createFile(atPath: new.path, contents: Data(), attributes: [.posixPermissions: 0o644])
        let s = store()
        await wait { names.contains("phrases.tsv.broken") }
        #expect((try? Data(contentsOf: broken)) == junk)
        s.add(meeting)
        await wait { saved != nil }
        #expect(saved == phrases(meeting).text)
        #expect(mode(file) == 0o600)

        chmod(file.path, 0)
        let t = store()
        await settle()
        #expect(t.phrases == Phrases())
        #expect(saved == nil)
        #expect(mode(broken) == 0)
        t.clear()
        #expect(names.isEmpty)
        #expect(Phrases(utf8: Data("会議\tかいぎ\tの\tの\t資料\tしりょう\n壊れた\t".utf8) + junk + Data("\n\t\n".utf8)).all.count == 1)
    }

    /// 再変換した文は元の文と入れ替え、先に自動確定した前半は残す
    @Test func replacesReconvertedText() {
        let s = PhraseStore()
        let wrong = learned("明日/あした の 会議/かいぎ の 史料/しりょう を")
        let right = learned("資料/しりょう を")
        s.add(meeting)
        s.add(wrong)
        s.add(right, replacing: "史料を")
        #expect(s.phrases == phrases(meeting, learned("明日/あした の 会議/かいぎ の 資料/しりょう を")))
        s.add(wrong, replacing: "明日の会議の資料を")
        #expect(s.phrases == phrases(meeting, wrong))
        // 間に別の文を確定していれば、入れ替えない
        let other = learned("確認/かくにん し ます")
        s.add(other)
        s.add(right, replacing: "史料を")
        #expect(s.phrases == phrases(meeting, wrong, other, right))
    }

    /// 同じ読みと表記を含む文だけを削除し、restore で並び順も保存内容も元に戻す
    @Test func forgetsPhrasesWithTheWord() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = store()
        // 読み込みの完了前に依頼された場合は、完了後に行う
        s.forget(Word("無い", "ない"))
        await settle()
        let other = learned("確認/かくにん し ます")
        let same = learned("会議/はなしあい の 資料/しりょう を")
        let cut = learned("仕入れ/しいれ に 行き/いき ます")
        let last = learned("明日/あした の 会議/かいぎ の 史料/しりょう を")
        [meeting, other, same, cut, last].forEach { s.add($0) }
        s.flush()
        let before = saved
        let all = s.phrases
        s.forget(Word("会議", "かいぎ"))
        #expect(
            s.phrases == phrases(other, same, cut) && saved == s.phrases.text
                && s.offered.continuing("かいぎの", limit: 2).isEmpty)
        // 削除後に再変換しても、削除した文は戻らない
        s.add(learned("資料/しりょう を"), replacing: "史料を")
        #expect(!s.phrases.text.contains("かいぎ"))
        s.clear()
        [meeting, other, same, cut, last].forEach { s.add($0) }
        // 語が文節の区切りで分かれていても見つけ、逆の順に restore すれば元に戻る
        s.forget(Word("会議", "かいぎ"))
        s.forget(Word("仕入れに行き", "しいれにいき"))
        #expect(s.phrases == phrases(other, same))
        s.restore(Word("仕入れに行き", "しいれにいき"))
        s.restore(Word("会議", "かいぎ"))
        #expect(s.phrases == all && saved == before)
        // 学習していない語と、復元済みの語では何も変わらない
        s.forget(Word("会", "かい"))
        s.restore(Word("会議", "かいぎ"))
        #expect(s.phrases == all)
        s.forget(Word("会議", "かいぎ"))
        s.add(other)
        s.restore(Word("会議", "かいぎ"))
        #expect(s.phrases == phrases(meeting, other, same, cut, last, other))
    }

    @Test func offersNothingInPrivate() {
        let s = PhraseStore()
        s.add(meeting)
        #expect(s.offered == phrases(meeting))
        s.learns = false
        s.add(learned("確認/かくにん し ます"))
        #expect(s.offered == Phrases() && s.phrases == phrases(meeting))
        s.learns = true
        #expect(s.offered == phrases(meeting))
    }

    /// 保存前、保存後、読み込み中のどの時点で消しても、何も残らないこと
    @Test func resetErasesEverything() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = store()
        await settle()
        s.add(meeting)
        s.clear()
        #expect(names.isEmpty)
        await settle()
        #expect(names.isEmpty)
        s.add(meeting)
        await wait { saved != nil }
        // 書き込み中にクラッシュして残ったファイルも削除する
        try! Data("書きかけ".utf8).write(to: file.appendingPathExtension("new"))
        let t = store()
        t.clear()
        #expect(names.isEmpty)
        await settle()
        #expect(names.isEmpty)
        #expect(t.phrases == Phrases())
        // 消した後に確定した文は学習する
        t.add(meeting)
        await wait { saved != nil }
        #expect(saved == phrases(meeting).text)
    }
}
