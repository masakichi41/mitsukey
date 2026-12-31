import Testing

@testable import MitsukeyCore

/// 全文再変換（⌃A）
@Suite struct Whole {
    private static let script =
        "今日/きょう は 医者/いしゃ に 行く/いく よ ここ で 履物/はきもの を 脱ぐ/ぬぐ 今日/きょう は 医者/いしゃ 行く/いく 今日/きょう 歯医者/はいしゃ に 行く/いく"
    private static let choices = [
        "きょうはいしゃにいく": ["今日/きょう は 医者/いしゃ に 行く/いく", "今日/きょう 歯医者/はいしゃ に 行く/いく", "今日/きょう は 医者/いしゃ に 幾/いく"],
        "ここではきものをぬぐ": ["ここ で 履物/はきもの を 脱ぐ/ぬぐ", "ここ では 着物/きもの を 脱ぐ/ぬぐ"],
    ]
    private func rig(_ typed: String = "kyouhaisyaniiku", on: Bool = true) -> Rig {
        var r = Rig(Self.script, ["いく": ["行く", "育"], "いしゃに": ["医者に", "慰謝に"]])
        r.choices = Self.choices
        r.s.options.editsInPlace = on
        r.type(typed)
        r.pause()
        return r
    }

    /// 「今日は|医者に」→「今日|歯医者に」のように区切りの違う文に変え、その区切りで文節に戻す
    @Test func otherWaysToSplit() {
        var r = rig()
        #expect(r.s.preedit.text == "今日は医者に行く")
        r.key(.whole)
        #expect(r.shown == "[今日は医者に行く]")
        #expect(r.visible == ["*今日は医者に行く", "今日歯医者に行く", "今日は医者に幾"])
        #expect(r.s.popup?.offset == 0)
        var a = r
        a.key(.whole)
        #expect(a.shown == "[今日歯医者に行く]")
        a.key(.up)
        #expect(a.shown == "[今日は医者に行く]")
        for k in [Key.space, .down] {
            a = r
            a.key(k)
            #expect(a.shown == "[今日歯医者に行く]")
        }
        // ← は最後の文節、→ は先頭の文節を選ぶ
        var b = a
        b.key(.left)
        #expect(b.shown == "今日歯医者に|[行く]")
        b.key(.left)
        #expect(b.shown == "今日|[歯医者に]|行く")
        b = a
        b.key(.right)
        #expect(b.shown == "[今日]|歯医者に行く")
        b.type("ha")
        #expect(b.shown == "今日|[は]|歯医者に行く")
        b = a
        b.key(.optionLeft)
        #expect(b.shown == "今日歯医者に|[いく]")
        b = a
        b.key(.optionBackspace)
        #expect(b.s.isEmpty)
        b = a
        b.key(.backspace)
        #expect(b.shown == "今日歯医者に|い")
        var k = rig("kokodehakimonowonugu")
        k.keys(.whole, .whole)
        #expect(k.shown == "[ここでは着物を脱ぐ]")
        k.eisu()
        #expect(k.text == "ここでは着物を脱ぐ")
    }

    /// 語ごとに学習し、変えた文節だけを選び直したとみなす
    @Test func commitsAndLearnsWordByWord() {
        for finish: [Key] in [[.enter, .enter], [.char("y"), .char("o"), .enter], []] {
            var r = rig()
            r.keys(.whole, .space)
            finish.forEach { r.key($0) }
            if finish.isEmpty { r.eisu() }
            #expect(r.text == "今日歯医者に行く" + (finish.contains(.char("y")) ? "よ" : ""), "\(finish)")
            let words = r.learned.joined()
            #expect(Array(words.map(\.surface).prefix(4)) == ["今日", "歯医者", "に", "行く"])
            #expect(Array(words.map(\.isChosen).prefix(4)) == [true, true, true, false])
        }
        // 全文再変換で何も選ばなければ、先に選んだ文節の選択を保つ
        var r = rig()
        r.keys(.left, .left, .down)
        #expect(r.shown == "今日は|[慰謝に]|行く")
        r.key(.whole)
        #expect(r.shown == "[今日は慰謝に行く]")
        #expect(r.visible.first == "*今日は慰謝に行く")
        r.eisu()
        #expect(r.text == "今日は慰謝に行く")
        #expect(r.learned.joined().filter(\.isChosen).map(\.surface) == ["慰謝に"])
    }

    @Test func escapeUngathers() {
        var r = rig()
        r.keys(.whole, .whole, .escape)
        #expect(r.shown == "今日は医者に行く")
        #expect(r.caret == 8..<8)
        r.type("yo")
        #expect(r.text + r.s.preedit.text == "今日は医者に行くよ")
        r = rig()
        r.keys(.left, .whole, .down, .escape)
        #expect(r.shown == "今日は医者に行く")
        // 再変換した文
        r = rig()
        r.eisu()
        r.run(r.s.reconvertLast())
        r.keys(.whole, .whole)
        #expect(r.shown == "[今日歯医者に行く]")
        r.eisu()
        #expect(r.text == "今日歯医者に行く")
    }

    /// 途中を直している間も、後ろの文節まで含める
    @Test func whileEditing() {
        var r = rig("kyouhaisyaiku")
        r.keys(.left, .left)
        r.type("ni")
        #expect(r.s.isEditing)
        r.key(.whole)
        #expect(r.shown == "[\(r.s.preedit.text)]")
        r.key(.whole)
        #expect(r.shown == "[今日歯医者に行く]")
        var e = r
        e.key(.escape)
        #expect(e.s.isEditing)
        e.key(.escape)
        #expect(!e.s.isEditing)
        #expect(e.s.reading == "きょうはいしゃいく")
        r.eisu()
        #expect(r.text == "今日歯医者に行く")
        // 文節の編集中（停止して変換後の形を表示している間も含む）
        for pauses in [false, true] {
            var o = rig("kyouhaisyaniiku")
            o.keys(.left, .left, .optionLeft, .backspace)
            o.type("lya")
            if pauses { o.pause() }
            o.key(.whole)
            #expect(o.s.reading == "きょうはいしゃにいく", "\(pauses)")
            #expect(o.s.segments.count == 1)
            o.key(.whole)
            #expect(o.shown == "[今日歯医者に行く]", "\(pauses)")
        }
        // esc でかなに戻した後
        r = rig()
        r.keys(.escape, .escape)
        #expect(r.shown == "きょうはいしゃにいく")
        r.key(.whole)
        #expect(r.visible.prefix(2) == ["*きょうはいしゃにいく", "今日は医者に行く"])
        r.keys(.whole, .whole)
        #expect(r.shown == "[今日歯医者に行く]")
        r.key(.left)
        #expect(r.shown == "今日歯医者に|[行く]")
    }

    @Test func deletedKanaStaysAsShown() {
        var r = rig("kyouhaisyanii")
        r.type("kuyo")
        r.keys(.left, .backspace)
        let kana = r.s.preedit.text
        r.key(.whole)
        #expect(r.shown == "[\(kana)]")
        r.keys(.right, .backspace)
        let shown = r.s.preedit.text
        r.eisu()
        #expect(r.text == shown)
    }

    /// 英単語はまたがず、1文節だけならその文節の候補を出すのと同じ
    @Test func stopsAtEnglish() {
        var r = Rig(Self.script, ["いく": ["行く", "育"]])
        r.choices = Self.choices
        r.english = ["github": "GitHub"]
        r.s.options.editsInPlace = true
        r.type("githubkyouhaisyaniiku")
        r.pause()
        let rest = String(r.s.preedit.text.dropFirst(6))
        #expect(r.s.preedit.text.hasPrefix("GitHub"))
        r.key(.whole)
        #expect(r.s.preedit.text == "GitHub" + rest)
        #expect(!(r.shown.split(separator: "[").last ?? "").contains("GitHub"))
        r = rig("kyouhaisyani")
        r.type("GitHub")
        r.key(.whole)
        #expect(r.shown == "今日は医者に|[GitHub]")
        r.keys(.left, .whole)
        #expect(r.shown == "[今日は医者に]|GitHub")
        r = rig("iku")
        var a = r
        r.key(.whole)
        a.key(.left)
        #expect(r.shown == a.shown && r.rows == a.rows)
        r.key(.whole)
        #expect(r.shown == "[育]")
        // 入力途中の子音は残す
        r = rig()
        r.type("k")
        r.key(.whole)
        #expect(r.shown == "[今日は医者に行く]|k")
        r.keys(.whole, .escape)
        #expect(r.shown == "今日は医者に行くk")
    }

    @Test func emojiAmongTheRows() {
        var r = Rig("にっこり 笑う/わらう よ")
        r.choices = ["にっこりわらう": ["にっこり 笑う/わらう", "にっこり わらう", "?😀/にっこりわらう", "にっこり 微笑う/わらう"]]
        r.s.options.editsInPlace = true
        r.type("nikkoriwarau")
        r.pause()
        r.key(.whole)
        #expect(r.visible == ["*にっこり笑う", "にっこりわらう", "😀", "にっこり微笑う"])
        r.keys(.whole, .whole)
        #expect(r.shown == "[😀]")
        var n = r
        n.key(.down)
        #expect(n.shown == "[にっこり微笑う]")
        n.key(.up)
        #expect(n.shown == "[😀]")
        var a = r
        a.eisu()
        #expect(a.text == "😀")
        #expect(a.learned.joined().map(\.surface) == ["😀"])
        #expect(a.learned.joined().map(\.reading) == ["にっこりわらう"])
        a = r
        a.type("yo")
        #expect(a.text + a.s.preedit.text == "😀よ")
        a = r
        a.key(.left)
        #expect(a.shown == "[😀]")
        a.key(.escape)
        #expect(a.shown == "にっこり笑う")
        a = r
        a.key(.optionLeft)
        #expect(a.shown == "[にっこりわらう]")
        a.key(.enter)
        #expect(a.shown == "😀")
        a = r
        a.key(.optionBackspace)
        #expect(a.s.isEmpty)
    }

    /// 遅れた変換は待ち、上限を過ぎたら表示どおりに処理を進める
    @Test func lateReplies() {
        var r = rig("kyouhaisyani")
        r.isSlow = true
        r.type("iku")
        r.keys(.whole, .whole)
        r.type("yo")
        #expect(r.s.isWaiting)
        r.isSlow = false
        r.answer()
        #expect(r.text + r.s.preedit.text == "今日歯医者に行くよ")
        r = rig("kyouhaisyani")
        r.isSlow = true
        r.type("iku")
        r.key(.whole)
        r.expireWait()
        #expect(!r.s.isWaiting)
        #expect(r.shown == "[今日は医者にいく]")
        #expect(r.s.popup == nil)
        r.answer()
        #expect(r.s.popup?.selected != nil)
        r.isSlow = false
        r.key(.down)
        #expect(r.shown == "[今日は医者に行く]")
    }

    /// editsInPlace がオフでも使え、未入力ならアプリに渡す
    @Test func worksWithoutEditingInPlace() {
        for on in [true, false] {
            #expect(Key(KeyPress(code: 0, control: true, base: "a"), editsInPlace: on) == .whole)
        }
        for c: Character in [";", "'"] {
            #expect(Key(KeyPress(code: 0, control: true, base: c), editsInPlace: true) == .script(.roman))
        }
        var r = rig(on: false)
        r.key(.whole)
        #expect(r.shown == "[今日は医者に行く]")
        #expect(r.visible == ["*今日は医者に行く", "今日歯医者に行く", "今日は医者に幾"])
        r.key(.whole)
        #expect(r.shown == "[今日歯医者に行く]")
        // オフの場合、続きは選んでいた位置ではなく文末に入る
        var end = r
        end.key(.left)
        end.type("yo")
        #expect(end.s.preedit.text == "今日歯医者に行くよ" && !end.s.isEditing, "\(end.shown)")
        r.eisu()
        #expect(r.text == "今日歯医者に行く")
        for on in [true, false] {
            var e = Rig()
            e.s.options.editsInPlace = on
            let consumed = e.key(.whole)
            #expect(!consumed)
        }
    }
}
