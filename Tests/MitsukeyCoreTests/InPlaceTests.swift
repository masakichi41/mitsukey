import Foundation
import Testing

@testable import MitsukeyCore

/// Options.editsInPlace: ←→ で選んだ文節の位置に入力して直す
@Suite struct InPlace {
    private static let script = """
        今日/きょう は 友達/ともだち と 公園/こうえん に 行く/いく 予定/よてい です 今日/きょう は 友達お/ともだちお 公園/こうえん に 行く/いく
        今日/きょう は 友達/ともだち と 会議/かいぎ に 行く/いく 予定/よてい 友達/ともだち と 家族/かぞく と 会議/かいぎ に 予定/よてい です 公園/こうえん に 行く/いく
        今日/きょう は 友達/ともだち と 家族/かぞく と 公園/こうえん に 行く/いく 予定/よてい 会議/かいぎ に 友達/ともだち と 公園/こうえん に 今日/きょう は 友達/ともだち と 行く/いく 家族/かぞく と 会議/かいぎ に 行く/いく 今日/きょう は 友達/ともだち と 公園/こうえん に 会議/かいぎ に
        """.replacing("\n", with: " ")
    private static let lists = [
        "こうえんに": ["公園に", "講演に", "公演に"], "いく": ["行く", "育"], "かぞくと": ["家族と", "かぞくと", "家族都"], "ともだちと": ["友達と", "友だちと"],
        "きょうは": ["今日は", "京は"],
    ]

    private func rig(_ typed: String = "kyouhatomodatitokouennniiku", on: Bool = true, others: [String: [[Word]]] = [:])
        -> Rig
    {
        var r = Rig(Self.script, Self.lists)
        r.s.options.editsInPlace = on
        r.others = others
        r.type(typed)
        r.pause()
        return r
    }

    /// 修正（友達お → 友達と）、追加、置き換え
    @Test func samples() {
        var fix = rig("kyouhatomodatiokouennniiku")
        #expect(fix.s.preedit.text == "今日は友達お公園に行く")
        fix.keys(.left, .left, .left, .backspace)
        #expect(fix.shown == "今日は|[ともだち]|公園に行く")
        fix.type("to")
        #expect(fix.shown == "今日は|[友達と]|公園に行く")
        var add = rig()
        add.keys(.left, .left, .left)
        add.type("kazokuto")
        #expect(add.shown == "今日は友達と|[家族と]|公園に行く")
        var redo = rig()
        redo.keys(.left, .left, .optionBackspace)
        #expect(redo.shown == "今日は友達と|行く")
        redo.type("kaigini")
        #expect(redo.shown == "今日は友達と|[会議に]|行く")
        // 英数キーで全体を確定し、文の順に学習する
        for (r, text, reading) in [
            (fix, "今日は友達と公園に行く", "きょうはともだちとこうえんにいく"), (add, "今日は友達と家族と公園に行く", "きょうはともだちとかぞくとこうえんにいく"),
            (redo, "今日は友達と会議に行く", "きょうはともだちとかいぎにいく"),
        ] {
            var r = r
            r.eisu()
            #expect(r.text == text)
            #expect(r.learned.joined().map(\.reading).joined() == reading)
            #expect(r.s.isEmpty)
        }
    }

    @Test func typingShowsWhereItGoes() {
        var r = rig()
        r.keys(.left, .left, .left)
        #expect(r.shown == "今日は|[友達と]|公園に行く")
        r.type("k")
        #expect(r.shown == "今日は友達と|[k]|公園に行く")
        #expect(r.caret == 7..<7)
        #expect(r.s.preedit.focused == 6..<7)
        #expect(r.s.popup == nil)
        r.type("azoku")
        #expect(r.caret == 8..<8)
        #expect(r.s.reading == "きょうはともだちとかぞくこうえんにいく")
        // ⌥ で入力する記号も同じ位置に入る
        r.key(.option("[", shift: false))
        #expect(r.s.reading == "きょうはともだちとかぞく［こうえんにいく")
    }

    /// 空になった位置にも入力でき、さらに消すと前の文節の末尾が消える
    @Test func deleteWorksAtTheClause() {
        var r = rig()
        r.keys(.left, .left, .backspace)
        #expect(r.shown == "今日は友達と|[こうえん]|行く")
        #expect(r.caret == 10..<10)
        var typed = r
        typed.type("de")
        #expect(typed.shown == "今日は友達と|[こうえんで]|行く")
        for _ in 0..<4 { r.key(.backspace) }
        #expect(r.shown == "今日は友達と|行く")
        #expect(r.caret == 6..<6)
        typed = r
        typed.type("kaigini")
        #expect(typed.shown == "今日は友達と|[会議に]|行く")
        r.key(.backspace)
        #expect(r.shown == "今日は|[ともだち]|行く")
        r.type("to")
        #expect(r.shown == "今日は|[友達と]|行く")
        // 先頭まで消した後の入力は、文頭に入る
        for _ in 0..<12 { r.key(.backspace) }
        #expect(r.shown == "行く")
        #expect(r.caret == 0..<0)
        #expect(!r.s.isEmpty)
        r.type("kaigini")
        #expect(r.shown == "[会議に]|行く")
    }

    @Test func optionDeleteRemovesTheClause() {
        var r = rig()
        r.key(.optionBackspace)
        #expect(r.shown == "今日は友達と公園に")
        r.key(.optionBackspace)
        #expect(r.shown == "今日は友達と")
        r.type("kaigini")
        #expect(r.shown == "今日は友達と会議に")
        r.keys(.optionBackspace, .optionBackspace, .optionBackspace)
        #expect(r.s.isEmpty)
        // 途中で消した場合、続きは消した位置に入る
        var m = rig()
        m.keys(.left, .left, .optionBackspace)
        #expect(m.shown == "今日は友達と|行く")
        #expect(m.caret == 6..<6)
        m.key(.optionBackspace)
        #expect(m.shown == "今日は|行く")
        m.type("kaigini")
        m.key(.optionBackspace)
        #expect(m.shown == "今日は|行く")
        m.keys(.optionBackspace, .optionBackspace)
        #expect(m.shown == "行く")
        m.key(.enter)
        #expect(m.shown == "行く")
        m.key(.optionBackspace)
        #expect(m.s.isEmpty)
        // 最後の文節を消した場合、続きは文末に入る
        var l = rig()
        l.keys(.left, .optionBackspace)
        #expect(l.shown == "今日は友達と公園に")
        l.type("kaigini")
        #expect(l.shown == "今日は友達と公園に会議に")
        // スペースで変換した文節
        var s = rig()
        s.keys(.left, .left, .left, .right, .space)
        #expect(s.shown == "今日は友達と|[講演に]|行く")
        s.key(.optionBackspace)
        #expect(s.shown == "今日は友達と|行く")
        // 句読点は1文節として消える
        var c = Rig("今日/きょう は 、")
        c.s.options.editsInPlace = true
        c.type("kyouha,")
        c.key(.optionBackspace)
        #expect(c.shown == "今日は")
        c.key(.optionBackspace)
        #expect(c.s.isEmpty)
        // 残った文節の末尾の「ん」を、入力途中の n に戻さない
        var n = Rig("産/さん 会議/かいぎ")
        n.s.options.editsInPlace = true
        n.type("sankaigi")
        n.key(.optionBackspace)
        #expect(n.shown == "産")
        n.keys(.left, .right)
        #expect(n.shown == "産")
        n.type("a")
        #expect(n.s.reading == "さんあ")
        // 入力途中の子音は単独で消え、前の文節を選んでいれば一緒に消える
        var p = rig()
        p.type("k")
        var q = p
        p.key(.optionBackspace)
        #expect(p.shown == "今日は友達と公園に行く")
        q.keys(.left, .optionBackspace)
        #expect(q.shown == "今日は友達と公園に")
    }

    @Test func arrowsLeaveTheClause() {
        var r = rig()
        r.keys(.left, .left, .left)
        r.type("kazokuto")
        var b = r
        b.key(.left)
        #expect(b.shown == "今日は|[友達と]|家族と公園に行く")
        b.key(.right)
        #expect(b.shown == "今日は友達と|[家族と]|公園に行く")
        r.key(.right)
        #expect(r.shown == "今日は友達と家族と|[公園に]|行く")
        r.key(.right)
        #expect(r.shown == "今日は友達と家族と公園に|[行く]")
        r.key(.right)
        #expect(r.shown == "今日は友達と家族と公園に行く")
        #expect(r.caret == 14..<14)
        #expect(r.s.popup == nil)
        r.type("yotei")
        #expect(r.text + r.s.preedit.text == "今日は友達と家族と公園に行く予定")
        // 文節を消した位置からは、その前後の文節を選ぶ
        var e = rig()
        e.keys(.left, .left, .optionBackspace)
        var f = e
        e.key(.left)
        #expect(e.shown == "今日は|[友達と]|行く")
        f.key(.right)
        #expect(f.shown == "今日は友達と|[行く]")
        // 文頭では、直している文節を選ぶ
        var h = rig()
        h.keys(.right, .optionBackspace)
        h.type("kaigini")
        #expect(h.shown == "[会議に]|友達と公園に行く")
        h.key(.left)
        #expect(h.shown == "[会議に]|友達と公園に行く")
        #expect(h.s.popup != nil)
    }

    /// 文末に戻ったら、語の途中で止めていた続きを入力できる
    @Test(arguments: [
        ("kyouhatomodatitokoue", "nni", "今日は友達と公園に"), ("kyouhatomodatitokouennik", "aigini", "今日は友達と公園に会議に"),
        ("kyouhatomodatitokouen", "ni", "今日は友達と公園に"), ("kyouhatomodatito", "kouenni", "今日は友達と公園に"),
    ])
    func typingContinuesAtTheEnd(_ typed: String, _ rest: String, _ want: String) {
        for back in [
            [Key.right], [.left, .right, .right], [.left, .char("k"), .char("a"), .backspace, .enter],
            [.left, .left, .char("k"), .char("a"), .backspace, .enter],
        ] {
            var r = rig(typed)
            r.key(.left)
            back.forEach { r.key($0) }
            r.type(rest)
            #expect(r.text + r.s.preedit.text == want, "\(typed) \(back) → \(r.text + r.s.preedit.text)")
        }
    }

    @Test func spaceChangesTheClause() {
        var r = rig()
        r.keys(.left, .left, .left)
        r.type("kazokuto")
        r.key(.space)
        #expect(r.shown == "今日は友達と|[かぞくと]|公園に行く")
        #expect(r.s.popup?.offset == 6)
        r.key(.space)
        #expect(r.shown == "今日は友達と|[家族都]|公園に行く")
        var t = r
        t.type("kaigini")
        #expect(t.shown == "今日は友達と|[家族都会議に]|公園に行く")
        t.eisu()
        #expect(t.text == "今日は友達と家族都会議に公園に行く")
        // 区切りを変えた場合、続きはその文節の後ろに入る
        t = r
        t.key(.shiftLeft)
        #expect(t.shown == "今日は友達と|[家族]|と公園に行く")
        t.type("ga")
        #expect(t.shown == "今日は友達と家族|[が]|と公園に行く")
        // 1回目の esc で候補を選ぶ前、2回目で直す前の文に戻る
        r.key(.escape)
        #expect(r.shown == "今日は友達と|[家族と]|公園に行く")
        r.key(.escape)
        #expect(r.shown == "今日は友達と公園に行く")
        #expect(r.caret == 11..<11)
        // 文節を消した位置では、前の文節（文頭なら次の文節）を選ぶだけ
        var e = rig()
        e.keys(.left, .left, .optionBackspace, .space)
        #expect(e.shown == "今日は|[友達と]|行く")
        e.key(.space)
        #expect(e.shown == "今日は|[友だちと]|行く")
        e = rig()
        e.keys(.right, .optionBackspace, .space)
        #expect(e.shown == "[友達と]|公園に行く")
        // 2文節を追加した場合、スペースで前の文節が変わっても、続きは追加した部分の末尾に入る
        var two = rig()
        two.others["かぞくとかいぎに"] = [Rig.words("課続/かぞく と 会議/かいぎ に")]
        two.keys(.left, .left, .left)
        two.type("kazokutokaigini")
        two.key(.space)
        #expect(two.shown == "今日は友達と|[課続と]|会議に公園に行く")
        two.type("iku")
        #expect(two.shown == "今日は友達と|[課続と会議に行く]|公園に行く")
    }

    /// 直している間の return は文末に戻り、文節を選んでいるだけなら確定する
    @Test func returnFinishesTheEdit() {
        var r = rig()
        r.keys(.left, .left, .left)
        r.type("kazokuto")
        r.key(.enter)
        #expect(r.shown == "今日は友達と家族と公園に行く")
        #expect(r.caret == 14..<14)
        #expect(r.inserted.isEmpty)
        var c = r
        c.key(.enter)
        #expect(c.text == "今日は友達と家族と公園に行く")
        #expect(c.s.isEmpty)
        // スペースで変換した後も、候補を閉じて文末に戻るまでは確定しない
        c = rig()
        c.keys(.left, .left, .left)
        c.type("kazokuto")
        c.keys(.space, .enter)
        #expect(c.shown == "今日は友達と|[かぞくと]|公園に行く")
        c.key(.enter)
        #expect(c.shown == "今日は友達とかぞくと公園に行く")
        c.key(.enter)
        #expect(c.text == "今日は友達とかぞくと公園に行く")
        // 文末に戻った後の esc は最後の文節だけをかなに戻し、直した部分は残す
        c = r
        c.key(.escape)
        #expect(c.shown == "今日は友達と家族と公園に|いく")
        // 変換結果が届く前に押した場合も、届いた時点で漢字になる
        var slow = rig()
        slow.keys(.left, .left, .left)
        slow.isSlow = true
        slow.type("kazokuto")
        slow.key(.enter)
        #expect(slow.s.preedit.text == "今日は友達とかぞくと公園に行く")
        slow.answer()
        #expect(slow.shown == "今日は友達と家族と公園に行く")
        var only = rig()
        only.keys(.left, .left, .enter)
        #expect(only.shown == "今日は友達と|[公園に]|行く")
        only.key(.enter)
        #expect(only.text == "今日は友達と公園に行く")
    }

    /// 何か所直していても、1回の esc で直す前の文に戻る
    @Test func escapeUndoesTheEdits() {
        var r = rig()
        r.keys(.left, .left, .left)
        r.type("kazokuto")
        r.keys(.right, .optionBackspace)
        r.type("kaigini")
        r.keys(.left, .optionBackspace)
        #expect(r.shown == "今日は友達と|会議に行く")
        r.key(.escape)
        #expect(r.shown == "今日は友達と公園に行く")
        #expect(r.caret == 11..<11)
        r.type("yotei")
        #expect(r.text + r.s.preedit.text == "今日は友達と公園に行く予定")
        // 再変換した文では、1回目でかなに、2回目で元の文に戻る
        var again = rig()
        again.eisu()
        again.run(again.s.reconvertLast())
        again.keys(.right)
        again.type("kazokuto")
        #expect(again.shown == "今日は友達と|[家族と]|公園に行く")
        again.key(.escape)
        #expect(again.shown == "きょうはともだちとかぞくとこうえんにいく")
        again.key(.escape)
        #expect(again.text == "今日は友達と公園に行く")
    }

    /// スペースで途中の文節を変えただけなら続きは文末に、←→ で移動したらその位置に入る
    @Test func typingAfterSpaceGoesToTheEnd() {
        for on in [false, true] {
            var r = rig(on: on, others: ["きょうはともだちとこうえんにいく": [Rig.words("今日/きょう は 友達/ともだち と 講演/こうえん に 行く/いく")]])
            r.key(.space)
            #expect(r.shown == "今日は友達と|[講演に]|行く")
            var t = r
            t.type("yotei")
            #expect(t.text + t.s.preedit.text == "今日は友達と講演に行く予定")
            t = r
            t.key(.backspace)
            #expect(t.shown == "今日は友達と講演に|い")
            r.keys(.left, .right)
            r.type("kaigini")
            #expect(r.text + r.s.preedit.text == (on ? "今日は友達と講演に会議に行く" : "今日は友達と講演に行く会議に"))
        }
    }

    /// 最後の文節を選んでいる場合と、設定がオフの場合は、動作を変えない
    @Test func otherwiseNothingChanges() {
        let ends: [[Key]] = [
            [.char("n"), .char("i")], [.backspace], [.backspace, .char("k"), .char("u")], [.enter], [.enter, .enter],
            [.escape], [.space, .char("k"), .char("a")], [.script(.katakana), .char("k"), .char("a")],
        ]
        for keys in ends {
            var a = rig(on: false)
            var b = rig()
            for k in [.left] + keys {
                a.key(k)
                b.key(k)
            }
            #expect(a.shown == b.shown && a.text == b.text && a.rows == b.rows, "\(keys)")
        }
        for keys: [Key] in [[], [.left], [.left, .left], [.space], [.escape], [.escape, .escape]] {
            var a = rig(on: false)
            var b = a
            keys.forEach {
                a.key($0)
                b.key($0)
            }
            a.key(.backspace)
            b.key(.optionBackspace)
            #expect(a.shown == b.shown, "\(keys)")
        }
        for keys: [Key] in [[], [.left], [.left, .left], [.space], [.escape], [.escape, .escape]] {
            for (option, plain) in [(Key.optionLeft, Key.left), (.optionRight, .right)] {
                var a = rig(on: false)
                var b = a
                keys.forEach {
                    a.key($0)
                    b.key($0)
                }
                a.key(plain)
                b.key(option)
                #expect(a.shown == b.shown && a.caret == b.caret && a.rows == b.rows, "\(keys) \(option)")
            }
        }
        var e = Rig()
        e.s.options.editsInPlace = true
        let consumed = e.key(.optionBackspace)
        #expect(!consumed)
        for k: Key in [.optionLeft, .optionRight] {
            let consumed = e.key(k)
            #expect(!consumed)
        }
        // Ghostty では ⌥ が届かないため、⌃ でも操作できる（オフの場合は Apple の割り当てと同じ）
        func control(_ c: Character, _ on: Bool) -> Key? {
            Key(KeyPress(code: 0, control: true, base: c), editsInPlace: on)
        }
        #expect("bfw".map { control($0, true) } == [.optionLeft, .optionRight, .optionBackspace])
        #expect("bfw".map { control($0, false) } == [.left, .right, .shiftRight])
        #expect(Key(KeyPress(code: 51, option: true)) == .optionBackspace)
        #expect(Key(KeyPress(code: 123, option: true)) == .optionLeft)
        #expect(Key(KeyPress(code: 124, option: true)) == .optionRight)
        #expect(Key(KeyPress(code: 123, shift: true, option: true)) == .shiftLeft)
    }

    /// 途中を直している間は、先頭の文節の自動確定と予測を止める
    @Test func nothingIsCommittedWhileEditing() {
        var r = rig()
        r.keys(.left, .left, .left)
        r.type("kazokutokaiginiyoteidesu")
        r.pause()
        #expect(r.inserted.isEmpty)
        #expect(r.s.preedit.text == "今日は友達と家族と会議に予定です公園に行く")
        r.key(.escape)
        #expect(r.shown == "今日は友達と公園に行く")
        r = rig()
        r.keys(.left, .left, .left)
        r.type("kazokuto")
        r.key(.enter)
        r.type("yotei")
        #expect(r.inserted.first == "今日は")
        #expect(r.text + r.s.preedit.text == "今日は友達と家族と公園に行く予定")
        var p = Rig(Self.script)
        p.s.options.editsInPlace = true
        p.s.phrases.add(Rig.words("家族/かぞく と 会議/かいぎ に").map { Learned($0.surface, $0.reading, isChosen: false) })
        p.type("kazokuto")
        p.pause()
        #expect(p.rows.contains("家族と会議に"))
        p.key(.delete)
        p.type("kyouhatomodatitokouennniiku")
        p.keys(.left, .left)
        p.type("kazokuto")
        p.pause()
        #expect(p.rows.isEmpty)
    }

    @Test func windowOpensAtTheClause() {
        var r = rig()
        r.others["かぞくと"] = [Rig.words("課続/かぞく と")]
        r.keys(.left, .left, .left)
        r.type("kazokuto")
        r.pause()
        #expect(r.s.popup?.offset == 6)
        #expect(r.rows.first == "課続と")
        r.key(.space)
        #expect(r.shown == "今日は友達と|[課続と]|公園に行く")
        r.type("kaigini")
        #expect(r.shown == "今日は友達と|[課続と会議に]|公園に行く")
        // 訂正の候補を選んでも、後ろの文節は残る
        var f = rig()
        f.fixes["kaxokuto"] = ("kazokuto", "家族/かぞく と")
        f.keys(.left, .left, .left)
        f.type("kaxokuto")
        f.pause()
        #expect(f.marks.first == .corrected)
        f.key(.space)
        #expect(f.shown == "今日は友達と|[家族と]|公園に行く")
        f.key(.space)
        #expect(f.s.preedit.text.hasSuffix("公園に行く"))
        f.type("kaigini")
        #expect(f.s.preedit.text.hasSuffix("会議に公園に行く"))
    }

    @Test func scriptsApplyToTheClause() {
        var r = rig()
        r.keys(.left, .left, .left)
        r.type("kazoku")
        r.key(.script(.katakana))
        #expect(r.shown == "今日は友達と|[カゾク]|公園に行く")
        r.type("to")
        #expect(r.shown == "今日は友達と|[カゾクと]|公園に行く")
        r.eisu()
        #expect(r.text == "今日は友達とカゾクと公園に行く")
        var e = rig()
        e.keys(.left, .left, .optionBackspace, .script(.katakana))
        #expect(e.shown == "今日は友達と|行く")
    }

    // MARK: 文節の編集

    /// カーソルの位置に ‸ を入れた表示
    private func seen(_ r: Rig) -> String {
        let u = Array(r.s.preedit.text.utf16)
        let i = r.caret.lowerBound
        return String(decoding: u[..<i], as: UTF16.self) + "‸" + String(decoding: u[i...], as: UTF16.self)
    }

    /// ⌥← は文節の編集を開始して末尾の1文字前へ、⌥→ は先頭の1文字後ろへ移動する
    @Test func optionArrowsOpenTheClause() {
        var r = rig()
        r.key(.optionLeft)
        #expect(r.shown == "今日は友達と公園に|[いく]")
        #expect(seen(r) == "今日は友達と公園にい‸く")
        #expect(r.s.popup == nil)
        r.key(.left)
        #expect(seen(r) == "今日は友達と公園に‸いく")
        r.keys(.right, .right)
        #expect(seen(r) == "今日は友達と公園にいく‸")
        #expect(r.shown == "今日は友達と公園に|[いく]")
        r.key(.right)
        #expect(r.shown == "今日は友達と公園に行く")
        #expect(r.caret == 11..<11)
        r = rig()
        r.key(.optionRight)
        #expect(seen(r) == "今日は友達と公園にい‸く")
        r = rig()
        r.keys(.left, .left, .optionRight)
        #expect(r.shown == "今日は友達と|[こうえんに]|行く")
        #expect(seen(r) == "今日は友達とこ‸うえんに行く")
        // 端を越えると、←→ は隣の文節の選択、⌥←→ は隣の文節の編集に移る
        r.key(.left)
        var b = r
        b.key(.left)
        #expect(b.shown == "今日は|[友達と]|公園に行く")
        #expect(b.s.popup != nil)
        r.key(.optionLeft)
        #expect(seen(r) == "今日はともだち‸と公園に行く")
        r.keys(.right, .right)
        #expect(r.shown == "今日は友達と|[公園に]|行く")
        r = rig()
        r.keys(.left, .left, .optionLeft, .right)
        #expect(seen(r) == "今日は友達とこうえんに‸行く")
        r.key(.optionRight)
        #expect(seen(r) == "今日は友達と公園にい‸く")
        r = rig()
        r.keys(.right, .optionRight, .left, .left, .optionLeft)
        #expect(seen(r) == "‸きょうは友達と公園に行く")
        r = rig()
        r.keys(.left, .left, .optionLeft, .home)
        #expect(seen(r) == "今日は友達と‸こうえんに行く")
        r.key(.end)
        #expect(seen(r) == "今日は友達とこうえんに‸行く")
    }

    /// 文節から離れるか、スペース、return、英数キーで変換する
    @Test func editsInsideTheClause() {
        // 「友達|お公園に」の「お」を「と」に直すと、前後をつなげて変換する
        let split = "今日/きょう は 友達/ともだち お公園/おこうえん に 行く/いく "
        var r = Rig(split + Self.script, Self.lists)
        r.s.options.editsInPlace = true
        r.type("kyouhatomodatiokouennniiku")
        r.pause()
        #expect(r.shown == "今日は友達お公園に行く")
        r.keys(.left, .left, .optionRight, .backspace)
        #expect(seen(r) == "今日は友達‸こうえんに行く")
        r.type("t")
        #expect(seen(r) == "今日は友達t‸こうえんに行く")
        r.type("o")
        #expect(seen(r) == "今日は友達と‸こうえんに行く")
        #expect(r.s.reading == "きょうはともだちとこうえんにいく")
        var d = r
        d.key(.enter)
        #expect(d.shown == "今日は友達と公園に行く")
        #expect(d.caret == 11..<11)
        #expect(d.inserted.isEmpty)
        d.type("yotei")
        #expect(d.text + d.s.preedit.text == "今日は友達と公園に行く予定")
        d = r
        d.eisu()
        #expect(d.text == "今日は友達と公園に行く")
        #expect(d.learned.joined().map(\.reading).joined() == "きょうはともだちとこうえんにいく")
        d = r
        d.run(d.s.commitVisible())
        #expect(d.text == "今日は友達と公園に行く")
        d = r
        d.key(.space)
        #expect(d.shown == "今日は|[友達と]|公園に行く")
        d.key(.space)
        #expect(d.shown == "今日は|[友だちと]|公園に行く")
        d.type("kazokuto")
        #expect(d.shown == "今日は友だちと|[家族と]|公園に行く")
        d = r
        d.key(.escape)
        #expect(d.shown == "今日は友達お公園に行く")
        #expect(d.caret == 11..<11)
        d = r
        d.key(.space)
        d.key(.escape)
        #expect(seen(d) == "今日は友達と‸こうえんに行く")
        d.key(.escape)
        #expect(d.shown == "今日は友達お公園に行く")
        // 変換が遅れた場合は、前後の文節の漢字を保ち、届いてから切り替える
        d = Rig(split + Self.script, Self.lists)
        d.s.options.editsInPlace = true
        d.type("kyouhatomodatiokouennniiku")
        d.pause()
        d.isSlow = true
        d.keys(.left, .left, .optionRight, .backspace)
        d.type("to")
        d.key(.enter)
        #expect(d.s.preedit.text == "今日は友達とこうえんに行く")
        d.answer()
        #expect(d.shown == "今日は友達と公園に行く")
        #expect(d.caret == 11..<11)
        // 変更せずに編集を終えれば、ユーザーが選んだ候補も元のまま
        var k = rig()
        k.keys(.left, .left, .space, .optionLeft)
        #expect(seen(k) == "今日は友達とこうえん‸に行く")
        k.keys(.left, .enter)
        #expect(k.shown == "今日は友達と講演に行く")
        k = rig()
        k.keys(.left, .left, .space, .left, .optionLeft, .backspace)
        k.type("ti")
        k.key(.enter)
        #expect(k.shown == "今日は友達と講演に行く")
    }

    /// 編集中に停止したら変換後の形を表示し、英数キーでは表示どおりに確定する
    @Test func pauseShowsTheClosedForm() {
        let split = "今日/きょう は 友達/ともだち お公園/おこうえん に 行く/いく "
        var r = Rig(split + Self.script, Self.lists)
        r.s.options.editsInPlace = true
        r.type("kyouhatomodatiokouennniiku")
        r.pause()
        r.keys(.left, .left, .optionRight)
        r.pause()
        #expect(seen(r) == "今日は友達お‸こうえんに行く")
        r.key(.backspace)
        r.type("to")
        #expect(seen(r) == "今日は友達と‸こうえんに行く")
        let kana = r
        r.pause()
        #expect(r.shown == "今日は|[友達と公園に]|行く")
        #expect(r.caret == 3..<9)
        #expect(r.s.popup == nil)
        #expect(r.s.isOpen)
        var d = r
        d.eisu()
        #expect(d.text == "今日は友達と公園に行く")
        #expect(d.learned.joined().map(\.reading).joined() == "きょうはともだちとこうえんにいく")
        d = r
        d.run(d.s.commitVisible())
        #expect(d.text == "今日は友達と公園に行く")
        d = r
        d.key(.enter)
        #expect(d.shown == "今日は友達と公園に行く")
        #expect(d.caret == 11..<11)
        d.type("yotei")
        #expect(d.text + d.s.preedit.text == "今日は友達と公園に行く予定")
        d = r
        d.key(.space)
        #expect(d.shown == "今日は|[友達と]|公園に行く")
        d.key(.escape)
        #expect(d.shown == r.shown && d.caret == r.caret)
        d.key(.escape)
        #expect(d.shown == "今日は友達お公園に行く")
        // 続けて編集でき、停止するたびに変換後の形を表示する
        d = r
        d.type("ka")
        #expect(seen(d) == "今日は友達とか‸こうえんに行く")
        d.keys(.backspace, .left)
        #expect(seen(d) == "今日は友達‸とこうえんに行く")
        d.pause()
        #expect(d.shown == "今日は|[友達と公園に]|行く")
        d.key(.right)
        #expect(seen(d) == "今日は友達と‸こうえんに行く")
        // 元の内容に戻した場合は、かなのまま表示する
        d = r
        d.key(.backspace)
        d.type("o")
        d.pause()
        #expect(seen(d) == "今日は友達お‸こうえんに行く")
        // 変換が遅れた場合は届いてから表示し、その前にキー入力があれば表示しない
        d = Rig(split + Self.script, Self.lists)
        d.s.options.editsInPlace = true
        d.type("kyouhatomodatiokouennniiku")
        d.pause()
        d.isSlow = true
        d.keys(.left, .left, .optionRight, .backspace)
        d.type("to")
        d.pause()
        #expect(seen(d) == "今日は友達と‸こうえんに行く")
        var e = d
        d.answer()
        #expect(d.shown == "今日は|[友達と公園に]|行く")
        e.key(.left)
        e.answer()
        #expect(seen(e) == "今日は友達‸とこうえんに行く")
        // 子音の途中で停止した場合は、かなとカーソルのまま
        d = kana
        d.type("k")
        d.pause()
        #expect(seen(d) == "今日は友達とk‸こうえんに行く")
        d.eisu()
        #expect(d.text == "今日は友達とkこうえんに行く")
        // 英単語
        var g = Rig(Self.script)
        g.english = ["githab": "GitHab", "github": "GitHub"]
        g.s.options.editsInPlace = true
        g.type("githabnokouennni")
        g.pause()
        g.keys(.right, .optionLeft, .backspace)
        g.type("u")
        #expect(seen(g).hasPrefix("GitHu‸b"))
        g.pause()
        #expect(g.shown.hasPrefix("[GitHub]"))
        let shown = g.s.preedit.text
        g.eisu()
        #expect(g.text == shown)
        // 停止する前に確定した場合も、英語に戻してから確定する
        g = Rig(Self.script)
        g.english = ["githab": "GitHab", "github": "GitHub"]
        g.s.options.editsInPlace = true
        g.type("githabnokouennni")
        g.pause()
        g.keys(.right, .optionLeft, .backspace)
        g.type("u")
        g.eisu()
        #expect(g.text == shown)
    }

    /// 英字1文字が混ざって変換できない文でも、編集を開始して戻るだけなら表示を変えない
    @Test func strayLettersStayAsShown() {
        for keys: [Key] in [
            [.optionLeft, .enter], [.optionLeft, .left, .right, .right, .right], [.left, .enter], [.left, .right],
        ] {
            var r = Rig()
            r.s.options.editsInPlace = true
            r.type("konoq2nohonda")
            r.pause()
            let shown = r.s.preedit.text
            keys.forEach { r.key($0) }
            #expect(r.s.preedit.text == shown, "\(keys)")
            r.eisu()
            #expect(r.text == shown, "\(keys)")
        }
        // 編集後に停止した場合は、表示どおりに確定する
        var r = Rig()
        r.s.options.editsInPlace = true
        r.type("konoq2nohonda")
        r.pause()
        r.keys(.optionLeft, .optionLeft, .backspace)
        r.type("to")
        r.pause()
        let shown = r.s.preedit.text
        r.eisu()
        #expect(r.text == shown)
        #expect(shown.contains("2"))
    }

    /// 文末に戻るだけでは「ん」の読み分けをやり直さず、続きの入力で読み分ける
    @Test func returningKeepsTheReading() {
        var r = Rig("今日/きょう は 権威/けんい 家族/かぞく と")
        r.s.options.editsInPlace = true
        r.type("kyouhakennikazokuto")
        r.pause()
        #expect(r.s.preedit.text == "今日は権威家族と")
        r.sentence = Rig.words("今日/きょう は 県/けん に 家族/かぞく と 行く/いく")
        r.keys(.optionLeft, .enter)
        #expect(r.s.preedit.text == "今日は権威家族と")
        #expect(r.s.reading == "きょうはけんいかぞくと")
        r.type("iku")
        #expect(r.s.preedit.text == "今日は県に家族と行く")
    }

    @Test func deleteCrossesTheEdge() {
        var r = rig()
        r.keys(.left, .left, .optionRight, .left, .backspace)
        #expect(seen(r) == "今日はともだち‸公園に行く")
        r.type("to")
        #expect(r.shown == "今日は|[友達と]|公園に行く")
        r = rig()
        r.keys(.left, .left, .optionRight, .backspace, .backspace)
        #expect(seen(r) == "今日はともだち‸うえんに行く")
        r.type("toko")
        #expect(seen(r) == "今日はともだちとこ‸うえんに行く")
        r.key(.enter)
        #expect(r.shown == "今日は友達と公園に行く")
        r = rig()
        r.keys(.optionLeft, .right, .backspace, .backspace)
        #expect(r.shown == "今日は友達と公園に")
        r.type("iku")
        #expect(r.shown == "今日は友達と公園に行く")
        r = rig()
        r.keys(.left, .left, .optionLeft, .optionBackspace)
        #expect(seen(r) == "今日は友達と‸行く")
        r.type("kaigini")
        #expect(r.shown == "今日は友達と|[会議に]|行く")
        r = rig("iku")
        r.keys(.optionLeft, .optionBackspace)
        #expect(r.s.isEmpty)
    }

    @Test func typingAtTheEndOfTheOpenClause() {
        var r = rig("kyouhatomodatitokoue")
        r.keys(.optionLeft, .right)
        r.type("nnni")
        #expect(r.shown == "今日は友達と公園に")
        r = rig()
        r.keys(.left, .left, .left, .optionLeft, .backspace, .right)
        r.type("kazokuto")
        #expect(r.s.reading == "きょうはともだとかぞくとこうえんにいく")
        r = rig()
        r.keys(.left, .left, .space, .optionLeft, .right)
        r.type("kaigini")
        #expect(r.shown == "今日は友達と講演に|[会議に]|行く")
    }

    /// 英単語はつづりのまま編集し、大文字はカーソルの位置で文節を分けて入力する
    @Test func englishOpensAsSpelled() {
        var r = Rig(Self.script)
        r.english = ["githab": "GitHab", "github": "GitHub"]
        r.s.options.editsInPlace = true
        r.type("githabnokouennni")
        r.pause()
        r.keys(.right, .optionLeft)
        #expect(r.shown.hasPrefix("[GitHab"))
        while r.s.preedit.text.utf16.count > 0, !seen(r).hasPrefix("GitHa‸") {
            let before = r.caret
            r.key(.left)
            if r.caret == before { break }
        }
        r.key(.backspace)
        r.type("u")
        #expect(seen(r).hasPrefix("GitHu‸b"))
        r.key(.enter)
        #expect(r.s.preedit.text.hasPrefix("GitHub"))
        var c = rig()
        c.keys(.left, .left, .optionRight, .left)
        c.type("GitHub")
        #expect(seen(c) == "今日は友達とGitHub‸公園に行く")
        c.eisu()
        #expect(c.text == "今日は友達とGitHub公園に行く")
        c = rig()
        c.keys(.left, .left, .optionRight)
        c.type("A")
        c.eisu()
        #expect(c.learned.joined().map(\.reading).joined() == "きょうはともだちとこAうえんにいく")
    }

    /// 遅れて届いた変換で前の文節が分かれても、直している位置がずれないこと
    @Test func lateRepliesKeepThePlace() {
        var r = Rig(Self.script, Self.lists)
        r.s.options.editsInPlace = true
        r.isSlow = true
        r.type("kyouhatomodatito")
        r.key(.left)
        r.expireWait()
        #expect(r.shown == "[きょうはともだちと]")
        r.key(.right)
        r.type("kouennniiku")
        r.key(.left)
        r.expireWait()
        #expect(r.shown == "きょうはともだちと|[こうえんにいく]")
        r.key(.left)
        r.type("kazokuto")
        #expect(r.shown == "きょうはともだちと|[かぞくと]|こうえんにいく")
        r.answer()
        r.pause()
        r.answer()
        #expect(r.shown == "今日は友達と|[家族と]|こうえんにいく")
        r.key(.left)
        r.answer()
        #expect(r.shown == "今日は|[友達と]|家族とこうえんにいく")
        r.keys(.escape, .enter)
        r.answer()
        #expect(r.shown == "今日は友達と家族と公園に行く")
    }

    @Test func englishGoesInPlace() {
        var r = rig()
        r.keys(.left, .left, .left)
        r.type("GitHub")
        #expect(r.shown == "今日は友達と|[GitHub]|公園に行く")
        r.keys(.backspace, .left)
        #expect(r.caret == 10..<10)
        r.keys(.right, .enter)
        #expect(r.shown == "今日は友達とGitHu公園に行く")
        r.type("yotei")
        r.eisu()
        #expect(r.text == "今日は友達とGitHu公園に行く予定")
        var k = rig()
        k.english = ["github": "GitHub"]
        k.keys(.left, .left, .left)
        k.type("githubto")
        #expect(k.shown == "今日は友達と|[GitHubと]|公園に行く")
        k.keys(.backspace, .backspace)
        #expect(k.shown == "今日は友達と|[GitHu]|公園に行く")
        k.eisu()
        #expect(k.text == "今日は友達とGitHu公園に行く")
    }
}

/// 文末がユーザーの選んだ文節でも、直した後の return で文字が二重にならないこと
@Suite struct InPlaceReview {
    @Test func returnDoesNotDoubleTheRun() {
        var r = Rig(
            "今日/きょう は 友達/ともだち と 公園/こうえん に 行く/いく 家族/かぞく と 会議/かいぎ に", ["いく": ["行く", "育"], "かぞくと": ["家族と", "家族都"]])
        r.s.options.editsInPlace = true
        r.type("kyouhatomodatitokouennniiku")
        r.pause()
        r.keys(.left, .down)
        #expect(r.shown.hasSuffix("[育]"), "\(r.shown)")
        r.keys(.left, .left)
        r.type("kazokuto")
        r.pause()
        r.key(.space)
        r.type("kaigini")
        r.pause()
        #expect(r.shown == "今日は友達と|[家族都会議に]|公園に育")
        let seen = r.s.preedit.text
        r.key(.enter)
        #expect(r.s.preedit.text == seen, "\(seen) → \(r.s.preedit.text)")
        r.eisu()
        #expect(r.text == seen, "\(r.text)")
    }
}
