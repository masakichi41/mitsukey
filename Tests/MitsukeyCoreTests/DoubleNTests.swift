import Testing

@testable import MitsukeyCore

/// 「nn」+母音の2通りの読み（sonna → そんあ、そんな）を読み分ける（Apple と同じ）
@Suite struct DoubleNTests {
    private func buffer(_ keys: String) -> RomajiBuffer { RomajiBuffer(typing: keys, fullWidthDigits: false) }

    @Test func otherReadings() {
        for (keys, kana, others) in [
            ("sonna", "そんあ", ["そんな"]), ("rennai", "れんあい", ["れんない"]), ("konnya", "こんや", ["こんにゃ"]),
            ("konnyaku", "こんやく", ["こんにゃく"]), ("tennou", "てんおう", ["てんのう"]),
            ("sonnna", "そんな", []), ("sona", "そな", []), ("nna", "んあ", []), ("kon'na", "こんな", []), ("sonnka", "そんか", []),
            ("konnnichiha", "こんにちは", []),
            ("annnanni", "あんなんい", ["あんなんに"]),
        ] {
            let b = buffer(keys)
            #expect(b.kana == kana, "\(keys)")
            #expect(b.otherReadings == others, "\(keys)")
            for r in others {
                let x = b.reread(as: r)
                #expect(x?.kana == r, "\(r)")
                #expect(x?.typed == keys, "\(r)")
                #expect(x?.otherReadings == [kana], "\(r)")
                #expect(x?.reread(as: kana)?.kana == kana, "\(r)")
            }
        }
        // 2か所あれば1か所ずつ替え、後ろから3か所目以前と、後ろに8文字続く箇所は対象外
        #expect(buffer("minnasonna").otherReadings == ["みんなそんあ", "みんあそんな"])
        #expect(buffer("minnasonna").reread(as: "みんなそんな")?.kana == "みんなそんな")
        #expect(buffer("minnagakouenndeasobu").otherReadings.isEmpty)
        #expect(buffer("sonna").reread(as: "そんか") == nil)
        // 途中までの読みが届いた場合は、続きの入力を残して合わせる
        #expect(buffer("sonnnnakotoha").reread(as: "そんんな")?.kana == "そんんなことは")
        #expect(buffer("sonnakotoha").reread(as: "そんな")?.kana == "そんなことは")
    }

    /// 後ろに十分な文字が続いた読みは確定し、以後は読み分けない
    @Test func settles() {
        var b = buffer("sonnako").reread(as: "そんなこ")!
        b.settleReadings()
        #expect(b.otherReadings == ["そんあこ"])
        "toha".forEach { b.insert($0) }
        b.settleReadings()
        #expect(b.otherReadings.isEmpty)
        #expect(b.kana == "そんなことは")
        #expect(b.typed == "sonnakotoha")
        #expect(b.plainKeys == "sonnnakotoha")
        #expect(b.reread(as: "そんあことは") == nil)
        #expect(b.reread(as: "そんな") != nil)
    }

    /// plainKeys は、読み分けなしで同じ読みになるキー入力（訂正の比較に使う）
    @Test func plainKeys() {
        let b = buffer("sonnahannni").reread(as: "そんなはんに")!
        #expect(b.plainKeys == "sonnnahannni")
        #expect(RomajiBuffer(typing: b.plainKeys, fullWidthDigits: false).kana == b.kana)
        #expect(buffer("rennai").plainKeys == "rennai")
    }

    @Test func readsAsTheWordMeant() {
        var r = Rig("そんな 恋愛/れんあい は 案内/あんない")
        r.type("sonna")
        #expect(r.shown == "そんな")
        r.type("rennai")
        #expect(r.shown == "そんな恋愛")
        r.type("ha")
        r.type("annai")
        #expect(r.shown == "そんな恋愛は案内")
        r.eisu()
        #expect(r.text == "そんな恋愛は案内")
        #expect(r.learned.flatMap { $0 }.map(\.reading).joined() == "そんなれんあいはあんない")
    }

    /// どちらの読みも語になる場合、1回目のスペースでもう一方の読みに変える
    @Test func spaceOffersTheOtherReading() {
        var r = Rig("単位/たんい です", ["たんにです": ["単にです", "丹にです"]])
        r.rereading = ["たんいです": "単に/たんに です"]
        r.type("tannidesu")
        #expect(r.shown == "単位です")
        r.key(.space)
        #expect(r.shown == "[単にです]")
        #expect(r.visible.contains("*単にです"))
        var done = r
        done.eisu()
        #expect(done.inserted == ["単にです"])
        #expect(done.learned.last?.first?.reading == "たんに")
        #expect(done.learned.last?.first?.isChosen == true)
        r.key(.escape)
        #expect(r.shown == "単位です")
        // 点差が大きければ、もう一方の読みは使わない
        var far = Rig("日本/にほん の", ["にほんの": ["日本の", "二本の"]])
        far.rereading = ["にほんの": "日本/にほん お"]
        far.lead = 6
        far.type("nihonno")
        far.key(.space)
        #expect(far.shown == "[二本の]")
    }

    @Test func editingAfterRereading() {
        var r = Rig("そんな 話/はなし")
        r.type("sonna")
        r.key(.backspace)
        #expect(r.shown == "そん")
        r.type("a")
        #expect(r.shown == "そんな")
        r.type("hanasi")
        #expect(r.shown == "そんな話")
        r.keys(.escape, .escape)
        #expect(r.s.preedit.text == "そんなはなし")
        var k = Rig("案内/あんない")
        k.type("annai")
        k.key(.script(.roman))
        #expect(k.s.preedit.text == "annai")
    }

    /// 応答が遅れても、すぐに確定しても、正しい読みで変換する
    @Test func lateReplies() {
        var r = Rig("そんな 話/はなし です")
        r.isSlow = true
        r.type("sonnahanasidesu")
        #expect(r.shown == "そんあはなしです")
        r.answer()
        #expect(r.shown == "そんな話です")
        var c = Rig("そんな 話/はなし です")
        c.isSlow = true
        c.type("sonnahanasidesu")
        // 変換の結果を待っている間は、確定できない
        #expect(!c.s.prepareToCommit().isReady)
        c.answer()
        c.eisu()
        #expect(c.text == "そんな話です")
        // 待機中に消したら結果を使わず、再入力で依頼し直す
        var d = Rig("そんな")
        d.isSlow = true
        d.type("sonna")
        d.key(.backspace)
        d.answer()
        #expect(d.shown == "そん")
        d.type("a")
        d.answer()
        #expect(d.shown == "そんな")
    }
}

/// n を省いた語と、つづりのまま入力した英単語が混在する場合
@Suite struct DoubleNWithEnglish {
    /// 入力どおりの sonna で依頼すると「そんあ」と読まれるため、読みを合わせた sonnna で依頼する
    @Test func keysAreSentAsRead() {
        var r = Rig("そんな こと を")
        r.english = ["github": "GitHub"]
        r.type("sonnakotowo")
        #expect(r.s.preedit.text.hasPrefix("そんな"))
        r.isSlow = true
        r.type("githubde")
        let asked = r.pending.compactMap { if case .convertKeys(let keys, _, _) = $0 { keys } else { nil } }
        #expect(asked.last == "sonnnakotowogithubde")
        r.answer()
        r.pause()
        r.answer()
        #expect(r.s.reading?.hasPrefix("そんなことを") == true, "\(r.shown)")
        r.eisu()
        #expect(r.learned.last?.map(\.reading).joined().hasPrefix("そんなことを") == true)
        #expect(r.inserted.joined().contains("GitHub"))
    }

    private func typed(_ keys: String, _ sentence: String = "", likely: [String] = []) -> (
        reading: String, inserted: String, asked: [String]
    ) {
        var r = Rig(sentence)
        var asked: [String] = []
        r.english = ["github": "GitHub"]
        r.likelyKeys = likely
        r.isSlow = true
        for k in keys {
            r.type(String(k))
            asked += r.pending.compactMap { if case .convertKeys(let keys, _, _) = $0 { keys } else { nil } }
            r.answer()
        }
        r.pause()
        r.answer()
        r.eisu()
        return (r.learned.last?.map(\.reading).joined() ?? "", r.inserted.joined(), asked)
    }

    /// 英単語の前の読みはかなの変換、後ろの読みは英語まじりの変換が決める
    @Test func readsEitherSideOfEnglish() {
        var t = typed("sonnakotowogithubdesuru", "そんな こと を")
        #expect(t.reading.hasPrefix("そんなことを"), "\(t)")
        #expect(t.inserted.contains("GitHub"), "\(t)")
        t = typed("annaiwogithubnikaku", "案内/あんない を")
        #expect(t.reading.hasPrefix("あんないを"), "\(t)")
        #expect(t.inserted.contains("GitHub"), "\(t)")
        t = typed("githubnoannaiwoyomu", likely: ["annnai"])
        #expect(t.reading.contains("のあんないをよむ"), "\(t)")
        #expect(t.inserted.hasPrefix("GitHub"), "\(t)")
        // 選んだ後は、その読み方のキー入力で依頼する
        #expect(t.asked.last == "githubnoannnaiwoyomu")
        // 「れんあい」のほうが確からしい場合
        t = typed("githubderennaisuru")
        #expect(t.reading.contains("でれんあいする"), "\(t)")
        #expect(t.inserted.hasPrefix("GitHub"), "\(t)")
        #expect(t.asked.last == "githubderennaisuru")
    }

    @Test func fullSpellingIsUnchanged() {
        let t = typed("sonnnakotowogithubdesuru", "そんな こと を")
        #expect(t.reading.hasPrefix("そんなことを"), "\(t)")
        #expect(t.inserted.contains("GitHub"), "\(t)")
        #expect(t.asked.allSatisfy("sonnnakotowogithubdesuru".hasPrefix))
    }

    /// 読み方を選び直した後も、かなを1文字ずつ消せて英単語は残る
    @Test func rereadKeepsTheTypedKeys() {
        var r = Rig()
        r.english = ["github": "GitHub"]
        r.likelyKeys = ["annnai"]
        r.type("githubnoannai")
        r.pause()
        #expect(r.s.reading?.hasSuffix("のあんない") == true, "\(r.shown)")
        for _ in "のあんない" { r.key(.backspace) }
        #expect(r.shown == "GitHub", "\(r.shown)")
        let b = RomajiBuffer(typing: "githubnoannai", fullWidthDigits: false)
        #expect(b.otherKeys == ["githubnoannnai"])
        #expect(b.reread(keys: "githubnoannnai")?.kana.hasSuffix("のあんない") == true)
        #expect(b.reread(keys: "githubnoannnai")?.typed == "githubnoannai")
        #expect(b.reread(keys: "githubnoannnai")?.reread(keys: "githubnoanna")?.kana.hasSuffix("のあんあい") == true)
    }

    /// 入力途中で「ちゃんね」と読まれた channe も、channel まで入力すれば英単語に戻る
    @Test func englishWordWithDoubleN() {
        var r = Rig("チャンネ/ちゃんね")
        r.english = ["channel": "channel"]
        r.likelyKeys = ["channel"]
        r.type("channe")
        #expect(r.shown == "チャンネ")
        r.type("l")
        r.pause()
        r.type("wo")
        r.eisu()
        #expect(r.inserted.joined().hasPrefix("channel"), "\(r.inserted)")
    }

    /// 語には、読みを合わせた sonnna ではなく、入力どおりの sonna を保持する
    @Test func wordsKeepTheTypedKeys() {
        var b = RomajiBuffer(typing: "sonnagithub", fullWidthDigits: false).reread(as: "そんな")!
        #expect(b.plainKeys == "sonnnagithub")
        #expect(b.typed == "sonnagithub")
        #expect(b.typedOffsets == [0, 1, 2, 3, 3, 4, 5, 6, 7, 8, 9, 10, 11])
        b = RomajiBuffer(typing: "kaigi", fullWidthDigits: false)
        #expect(b.typedOffsets == Array(0...5))
    }
}
