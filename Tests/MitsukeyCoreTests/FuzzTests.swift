import Foundation
import Testing

@testable import MitsukeyCore

/// 乱数テスト用の変換エンジン（入力した文字と比べられるよう、かなに戻せる偽の漢字を返す）
private struct FakeEngine {
    var s = Session()
    var text = "", timers: [(MitsukeyCore.Timer, Int)] = [], pending: [Effect] = []
    /// true の間は依頼を pending にため、answer で返す
    var isSlow = false
    /// キー入力の一部を英単語として返す
    var findsEnglish = false
    /// 停止時に、訂正の候補を無作為に返す
    var findsTypos = false
    var learned: [Learned] = []
    /// 読みに含まれていれば使う登録語
    var own: Word?
    var asks: [Effect] = []
    /// 不確かな箇所を無くし、サジェストウィンドウに予測だけを出す
    var isSure = false
    var offered: [(reading: String, fixed: String)] = []

    /// 漢字の見込みで、指定すると表示の判定を有効にする
    var probability: Double?

    init(probability p: Double? = nil) {
        probability = p
        if let p { s.use(.always(p)) } else { s.judge.showsAll = true }
    }

    private static let lumps = ["という", "について", "ではない", "による"]

    static func words(_ reading: String) -> [Word] {
        let r = Array(reading)
        var out: [Word] = []
        var i = 0
        while i < r.count {
            // 変換エンジンは「という」などを1語で返すが、文節はその途中で区切られる
            if let w = lumps.first(where: { String(r[i...]).hasPrefix($0) }) {
                out.append(Word(w, w))
                i += w.count
                continue
            }
            guard i + 3 <= r.count, r[i].isHiragana, r[i + 1].isHiragana else {
                out.append(Word(String(r[i...]), String(r[i...])))
                break
            }
            let kanji = r[i...(i + 1)].map {
                Character(Unicode.Scalar($0.unicodeScalars.first!.value - 0x3041 + 0x4E00)!)
            }
            out.append(Word(String(kanji), String(r[i...(i + 1)])))
            out.append(Word(String(r[i + 2]), String(r[i + 2])))
            i += 3
        }
        return out
    }

    func words(_ reading: String) -> [Word] {
        guard let own, let r = reading.range(of: own.reading) else { return Self.words(reading) }
        return Self.words(String(reading[..<r.lowerBound])) + [own] + words(String(reading[r.upperBound...]))
    }

    static func kana(_ s: String) -> String {
        String(
            String.UnicodeScalarView(
                s.unicodeScalars.filter { $0 != "\u{3000}" && $0 != " " }.map {
                    (0x4E00..<0x4E60).contains($0.value) ? Unicode.Scalar($0.value - 0x4E00 + 0x3041)! : $0
                })
        ).typedBack
    }

    static func keyWords(_ keys: String) -> [KeyWord] {
        var words: [KeyWord] = []
        var rest = Substring(keys)
        var i = 0
        while !rest.isEmpty {
            let n = min(rest.count, [2, 5, 3, 7, 1, 4][(i + keys.count) % 6])
            let piece = String(rest.prefix(n))
            rest = rest.dropFirst(n)
            i += 1
            let isWord = n >= 4 && piece.allSatisfy(\.isLetter)
            words.append(KeyWord(isWord ? piece.capitalized : KeyWord("", keys: piece).kana, keys: piece))
        }
        return words
    }

    mutating func run(_ effects: [Effect]) {
        for e in effects {
            switch e {
            case .insert(let t): text += t
            case .takeBack(let t):
                #expect(text.hasSuffix(t))
                text.removeLast(min(t.count, text.count))
            case .learn(let w): learned += w
            case .timer(let t, let token): timers.append((t, token))
            default:
                asks.append(e)
                if isSlow { pending.append(e) } else { reply(e) }
            }
        }
    }

    mutating func reply(_ e: Effect) {
        switch e {
        case .convert(let r, let left, _, _):
            let stats = probability.map { _ in
                ReadingStats(
                    next: .init(repeating: .init(end: 0, particle: 0, entropy: 0, best: 0), count: r.count),
                    logp: .init(repeating: 0, count: r.count))
            }
            // 2番目以降の候補とヒントは、どれか1語か全体をカタカナにし、変更箇所を散らす
            let best = words(r)
            let n = r.count
            func changed(_ i: Int) -> [Word] {
                var w = best
                w[i % w.count].surface = w[i % w.count].reading.katakana
                return w
            }
            let gap = isSure ? 9 : Double(n % 5)
            let others = [
                Candidate(words: changed(n), score: -gap), Candidate(words: [Word(r.katakana, r)], score: -gap - 1),
            ]
            let hints =
                n % 4 == 0
                ? [
                    Candidate(
                        words: changed(n / 2), score: 0,
                        kind: [.registered, .english, .spelling, .marks, .symbol][n / 4 % 5])
                ] : []
            run(
                s.converted(
                    Conversion(
                        reading: r, candidates: [Candidate(words: best, score: 0)] + others, hints: hints, stats: stats),
                    left: left))
        case .list(let r, let left): run(s.listed([Choice(words(r)), Choice(r.katakana, r)], reading: r, left: left))
        case .convertKeys(let k, let left, _):
            run(s.convertedKeys(findsEnglish ? Self.keyWords(k) : [], keys: k, left: left))
        case .correct(let k, let left):
            let all = findsTypos ? Typo.fixes(of: k) : []
            guard !all.isEmpty else { break }
            var f = all[Int(k.unicodeScalars.reduce(UInt32(k.count)) { $0 &* 31 &+ $1.value } % UInt32(all.count))]
            f.words = Self.words(f.reading)
            offered.append((Typo.reading(of: k), f.reading))
            run(s.corrected(f, keys: k, left: left))
        case .predict(let q): run(s.predicted(q.past, for: q))
        default: break
        }
    }

    /// 順番を入れ替えて答える（5回に1回は応答しない）
    mutating func answer(_ random: (Int) -> Int) {
        while !pending.isEmpty {
            let e = pending.remove(at: random(pending.count))
            if random(5) == 0 { s.unanswered(e) } else { reply(e) }
        }
    }

    /// 予測が当たるよう、入力した文のさまざまな末尾から始まる文を記録する
    mutating func remember(_ typed: String, then next: String) {
        s.phrases = Phrases()
        for n in 4...12 where n <= typed.count {
            s.phrases.add(Self.words(typed.suffix(n) + next).map { Learned($0.surface, $0.reading, isChosen: false) })
        }
    }

    /// 選択中の予測のうち、まだ入力していない読み（区切り直しの待機中は選択が外れている）
    var ahead: String {
        s.isWaiting
            ? ""
            : s.segments.compactMap { g in
                g.typedReading.map { g.words.reading.hasPrefix($0) ? String(g.words.reading.dropFirst($0.count)) : "" }
            }.joined()
    }

    mutating func key(_ k: Key) { run(s.handle(k).effects) }
    mutating func type(_ t: String) { t.forEach { key(.char($0)) } }
    mutating func fire(_ kind: MitsukeyCore.Timer) {
        // pause は lull の後に発火する
        if kind == .pause, timers.last(where: { $0.0 != .wait })?.0 == .lull { fire(.lull) }
        if let t = timers.last(where: { $0.0 == kind }) { run(s.fired(kind, token: t.1)) }
    }
    mutating func eisu() {
        run(s.prepareToCommit().effects)
        run(s.commitAll())
    }
}

private struct Dice {
    var seed: UInt64
    mutating func roll(_ n: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int(seed >> 33) % n
    }
}

@Suite(.timeLimit(.minutes(10))) struct Fuzz {
    /// 句読点の種類を変えても、句読点の文字以外は表示、確定、学習、依頼が同じになること
    @Test(arguments: Punctuation.allCases.dropFirst()) func marksChangeNothingElse(_ kind: Punctuation) {
        let keys: [Key] = [
            .space, .space, .enter, .left, .right, .down, .shiftLeft, .escape, .backspace, .whole, .optionLeft,
            .script(.katakana), .script(.hiragana),
        ]
        let letters = Array("aiueokstnhmyrwg,,..,1")
        var dice = Dice(seed: 500 + UInt64(kind.rawValue))
        var seen = 0
        var own = 0
        for round in 0..<200 {
            var a = FakeEngine()
            var b = FakeEngine()
            var trace: [String] = []
            b.s.options.punctuation = kind
            func both(_ f: (inout FakeEngine) -> Void) {
                f(&a)
                f(&b)
            }
            // 文節の区切り（を）で分かれる登録語
            both {
                $0.own = Word("甲。を乙、", "あをか")
                $0.s.options.use([UserWord("あをか", "甲。を乙、")!])
            }
            func want(_ s: String) -> String {
                ["甲。", "乙、"].reduce(kind.shown(s)) { $0.replacing(kind.shown($1), with: $1) }
            }
            both {
                $0.findsEnglish = round % 3 != 0
                $0.findsTypos = round % 4 < 2
                $0.s.options.editsInPlace = round % 5 < 3
                $0.probability = round % 2 == 0 ? 0.5 : nil
            }
            for _ in 0..<50 {
                switch dice.roll(13) {
                case 12:
                    trace.append("awoka")
                    both { $0.type("awoka") }
                case 0...6:
                    let c = letters[dice.roll(letters.count)]
                    trace.append(String(c))
                    both { $0.type(String(c)) }
                case 7, 8:
                    let k = keys[dice.roll(keys.count)]
                    trace.append("<\(k)>")
                    both { $0.key(k) }
                case 9:
                    trace.append("<止まる>")
                    both { $0.fire(.pause) }
                case 10:
                    if dice.roll(3) == 0 {
                        trace.append("<英数>")
                        both { $0.eisu() }
                    } else if let l = a.s.lastText, a.text.hasSuffix(l) {
                        trace.append("<変換し直し>")
                        both { $0.run($0.s.reconvertLast()) }
                    }
                default:
                    let t = ["前の文、", "それ。", "3.5、"][dice.roll(3)]
                    trace.append("<文脈>")
                    a.run(a.s.setContext(t))
                    b.run(b.s.setContext(kind.shown(t)))
                }
                seen += b.s.preedit.text.contains { kind.marks.contains($0) } ? 1 : 0
                own += b.s.preedit.text.contains("乙、") ? 1 : 0
                func state(_ r: FakeEngine, _ f: (String) -> String) -> [String] {
                    [
                        f(r.text), f(r.s.preedit.text), "\(r.s.preedit.selection)",
                        "\(r.s.popup?.rows.map { f($0.text) } ?? []) \(r.s.popup?.selected ?? -1)", r.s.context,
                        r.learned.map(\.surface).joined(separator: "/"), "\(r.asks.suffix(5))",
                    ]
                }
                let (x, y) = (state(a, want), state(b) { $0 })
                if x != y {
                    Issue.record("\(kind) \(trace.joined(separator: " "))\n\(zip(x, y).filter { $0 != $1 })")
                    return
                }
            }
        }
        #expect(seen > 500 && own > 300, "\(seen) \(own)")
    }

    /// 自動確定、予測、区切りの変更、再変換などを混ぜても、文字の欠落や入れ替わりが無いこと
    @Test(arguments: 0..<4) func typedTextSurvives(_ part: Int) {
        let syllables = "a i u e o ka ki ku shi sya tta kkyo nn n' ha wo ni mu ryo ga ji tu no de to , -".split(
            separator: " "
        ).map(String.init)
        let moves: [Key] = [
            .space, .space, .shiftSpace, .enter, .tab, .left, .left, .right, .up, .down, .shiftLeft, .shiftRight, .home,
            .end, .pageDown, .script(.katakana), .script(.hiragana),
        ]
        var dice = Dice(seed: 2026 + UInt64(part))
        var accepted = 0
        for round in 0..<250 {
            var r = FakeEngine()
            var typed = RomajiBuffer()
            var trace: [String] = []
            var ahead = ""
            r.isSlow = round % 3 != 0
            r.isSure = round % 4 < 2
            func finish() {
                if !typed.pending.isEmpty {
                    r.type("a")
                    typed.insert("a")
                    trace.append("a")
                }
            }
            func check() -> Bool {
                let now = FakeEngine.kana(r.text + r.s.preedit.text)
                let want = typed.kana + typed.pending + r.ahead
                if now != want {
                    Issue.record("打った字 \(want)\nいまの字 \(now)\n操作 \(trace.suffix(30).joined(separator: " "))")
                }
                return now == want
            }
            for _ in 0..<70 {
                ahead = r.ahead
                // 予測を選んだまま進むと、予測の分も入力したことになる
                func accept() {
                    if !ahead.isEmpty {
                        typed.append(RomajiBuffer(spelling: ahead))
                        ahead = ""
                        accepted += 1
                    }
                }
                switch dice.roll(17) {
                case 0...7:
                    accept()
                    let t = syllables[dice.roll(syllables.count)]
                    r.type(t)
                    t.forEach { typed.insert($0) }
                    trace.append(t)
                case 16:
                    // 予測を選ぶ（続きの入力、確定、削除は後の操作に任せる）
                    r.remember(typed.kana, then: ["かきく", "さしすせそた", "な"][dice.roll(3)])
                    r.fire(.lull)
                    r.answer { dice.roll($0) }
                    r.fire(.pause)
                    trace.append("<予測>")
                    for _ in 0..<4 { r.answer { dice.roll($0) } }
                    if !r.s.isWaiting, let rows = r.s.popup?.rows,
                        let i = rows.lastIndex(where: { FakeEngine.kana($0.text).count > 4 })
                    {
                        r.run(r.s.choose(i))
                        trace.append("<選ぶ>")
                    }
                case 8...10:
                    finish()
                    let k = moves[dice.roll(moves.count)]
                    r.key(k)
                    trace.append("<\(k)>")
                case 11:
                    r.fire(.pause)
                    trace.append("<止まる>")
                case 12:
                    r.answer { dice.roll($0) }
                    trace.append("<返事>")
                case 13:
                    r.fire(.wait)
                    trace.append("<待ち切れ>")
                case 14 where round % 2 == 0 && !r.s.isWaiting && !r.s.isEmpty:
                    accept()
                    r.key(.backspace)
                    typed.deleteBackward()
                    trace.append("<delete>")
                case 15:
                    if ahead.isEmpty { finish() }
                    if dice.roll(3) == 0 {
                        accept()
                        r.eisu()
                        trace.append("<英数>")
                    } else if dice.roll(3) == 0, let l = r.s.lastText, r.text.hasSuffix(l) {
                        r.run(r.s.reconvertLast())
                        trace.append("<変換し直し>")
                    }
                default: break
                }
                // 選択中の予測が、選び直されずに確定した場合
                if !ahead.isEmpty, r.ahead.isEmpty, !r.s.isWaiting,
                    FakeEngine.kana(r.text + r.s.preedit.text).hasSuffix(ahead)
                {
                    accept()
                }
                // 待機中のキー入力は表示に反映されないため、待機が終わってから比べる
                if !r.s.isWaiting, !check() { return }
            }
            ahead = r.ahead
            if ahead.isEmpty { finish() } else { typed.append(RomajiBuffer(spelling: ahead)) }
            r.eisu()
            if !check() { return }
        }
        // 不確かな候補の表示中や、応答が遅れた場合は予測を出さないため、回数は少ない
        #expect(accepted > 20)
    }

    /// 訂正の候補を選んだ後の操作でも、文字の欠落や入れ替わりが無いこと
    @Test(arguments: 0..<4) func fixedTextSurvives(_ part: Int) {
        let syllables = "a i u e o ka ki ku shi sya tta kkyo nn n' ha wo ni mu ryo ga ji tu no de to , -".split(
            separator: " "
        ).map(String.init)
        let moves: [Key] = [
            .space, .space, .shiftSpace, .enter, .tab, .left, .left, .right, .up, .down, .shiftLeft, .shiftRight, .home,
            .end, .pageDown, .script(.katakana), .script(.hiragana),
        ]
        var dice = Dice(seed: 1225 + UInt64(part))
        var taken = 0
        for round in 0..<250 {
            var r = FakeEngine()
            // ありうる入力内容の一覧（訂正の候補が届くたびに、選んだ場合の内容を加える）
            var typed = [RomajiBuffer()]
            var trace: [String] = []
            var seen = 0
            r.isSlow = round % 3 != 0
            r.findsTypos = round % 4 < 2
            func insert(_ t: String) {
                r.type(t)
                for i in typed.indices { t.forEach { typed[i].insert($0) } }
                trace.append(t)
            }
            func finish() { if !typed[0].pending.isEmpty { insert("a") } }
            func check() -> Bool {
                let now = FakeEngine.kana(r.text + r.s.preedit.text)
                let same = typed.filter { ($0.kana + $0.pending).hiragana == now }
                if same.isEmpty {
                    Issue.record(
                        "打った字 \(typed.map { $0.kana + $0.pending })\nいまの字 \(now)\n操作 \(trace.suffix(30).joined(separator: " "))"
                    )
                }
                // 候補が閉じていれば、選び直しで別の内容に変わることは無い
                if r.s.popup == nil, !same.isEmpty { typed = [same[0]] }
                return !same.isEmpty
            }
            for _ in 0..<70 {
                switch dice.roll(16) {
                case 0...7: insert(syllables[dice.roll(syllables.count)])
                case 8...10:
                    finish()
                    let k = moves[dice.roll(moves.count)]
                    r.key(k)
                    trace.append("<\(k)>")
                    if let p = r.s.popup, let i = p.selected, p.rows[i].mark == .corrected { taken += 1 }
                case 11:
                    r.fire(.pause)
                    trace.append("<止まる>")
                    // 訂正の候補が出たら半分はすぐに選び、その後の操作は次の周回に任せる
                    if r.s.popup?.rows.first?.mark == .corrected, typed[0].pending.isEmpty, dice.roll(2) == 0 {
                        r.key(.space)
                        trace.append("<選ぶ>")
                        taken += 1
                    }
                case 12:
                    r.answer { dice.roll($0) }
                    trace.append("<返事>")
                case 13:
                    r.fire(.wait)
                    trace.append("<待ち切れ>")
                case 14 where round % 2 == 0 && !r.s.isWaiting && !r.s.isEmpty:
                    r.key(.backspace)
                    for i in typed.indices { typed[i].deleteBackward() }
                    trace.append("<delete>")
                case 15:
                    finish()
                    if dice.roll(3) == 0 {
                        r.eisu()
                        trace.append("<英数>")
                    } else if dice.roll(3) == 0, let l = r.s.lastText, r.text.hasSuffix(l) {
                        r.run(r.s.reconvertLast())
                        trace.append("<変換し直し>")
                    }
                default: break
                }
                for o in r.offered[seen...] {
                    trace.append("<訂正 \(o.reading)→\(o.fixed)>")
                    typed += typed.compactMap { v in
                        v.pending.isEmpty && v.kana.hasSuffix(o.reading)
                            ? RomajiBuffer(spelling: String(v.kana.dropLast(o.reading.count)) + o.fixed) : nil
                    }
                }
                seen = r.offered.count
                // 待機中のキー入力は表示に反映されないため、待機が終わってから比べる
                if !r.s.isWaiting, !check() { return }
            }
            finish()
            r.eisu()
            if !check() { return }
        }
        // 訂正の候補を選ぶ場面を、実際に通ったことを確かめる
        #expect(taken > 15)
    }

    /// 停止後の表示が、そのまま英数キーで確定されること
    /// scripts/check.sh（FAST）では、4つに分けて並列に実行する
    #if FAST
        static let restingParts = 4
    #else
        static let restingParts = 1
    #endif
    @Test(arguments: [0.9, 0.5, 0.1], 0..<restingParts) func restingDisplayIsWhatGetsCommitted(
        _ probability: Double, _ part: Int
    ) {
        let syllables =
            "a i u e o ka ki ku shi sya tta kkyo nn n' ha wo ni mu ryo ga ji tu no de to toiu nituite dehanai".split(
                separator: " "
            ).map(String.init)
        var dice = Dice(seed: 4242 + UInt64(part))
        var checked = 0
        var predicted = 0
        var offered = 0
        for round in 0..<(220 / Self.restingParts) {
            var r = FakeEngine(probability: probability)
            var trace: [String] = []
            r.findsTypos = round % 2 == 0
            for _ in 0..<40 {
                switch dice.roll(10) {
                case 0...6:
                    let t = syllables[dice.roll(syllables.count)]
                    r.type(t)
                    trace.append(t)
                case 7:
                    if !r.s.isEmpty {
                        r.key(.backspace)
                        trace.append("<delete>")
                    }
                default:
                    r.remember(FakeEngine.kana(r.s.preedit.text), then: "かきくけこ")
                    r.fire(.pause)
                    trace.append("<止まる>")
                    let shown = r.s.preedit
                    offered += r.s.popup?.rows.first?.mark == .corrected ? 1 : 0
                    // 予測や訂正の候補は、選ぶまで表示を変えず、選んだらそのまま確定される
                    for i in (r.s.popup?.rows ?? []).indices {
                        var c = r
                        c.run(c.s.choose(i))
                        let chosen = c.s.preedit.text
                        if !c.ahead.isEmpty { predicted += 1 }
                        c.eisu()
                        if String(c.text.dropFirst(r.text.count)) != chosen {
                            Issue.record(
                                "選んだ後 \(chosen)\n英数で確定 \(c.text)\n操作 \(trace.suffix(20).joined(separator: " "))")
                            return
                        }
                    }
                    // 子音の途中で停止した場合は対象外
                    guard !r.s.isEmpty, shown.text.last?.isASCII == false else { break }
                    var c = r
                    c.eisu()
                    let committed = String(c.text.dropFirst(r.text.count))
                    checked += 1
                    if committed != shown.text {
                        Issue.record(
                            "止まった後 \(shown.text)\n英数で確定 \(committed)\n操作 \(trace.suffix(20).joined(separator: " "))")
                        return
                    }
                }
            }
        }
        #expect(checked > 900 / Self.restingParts && predicted > 300 / Self.restingParts)
        #expect(offered > 100 / Self.restingParts)
    }

    /// editsInPlace: 入力、削除、esc が入力位置に反映され、残りの文字が失われないこと
    @Test(arguments: 0..<4) func editsGoWhereTheCaretIs(_ part: Int) {
        /// 入力位置の前後の文字（done は確定済みの文字数）
        struct Place: Equatable {
            var left = "", right = "", done = 0
            var text: String { left + right }
        }
        let syllables = "a i u e o ka ki ku shi sya tta kkyo n' ha wo mu ryo ga ji tu de to , -".split(separator: " ")
            .map(String.init)
        let turns: [Key] = [
            .space, .space, .down, .up, .shiftSpace, .tab, .pageDown, .script(.katakana), .script(.hiragana), .whole,
            .whole, .whole,
        ]
        var dice = Dice(seed: 1227 + UInt64(part))
        var inside = 0
        var undone = 0
        var returned = 0
        var opened = 0
        var closed = 0
        for round in 0..<300 {
            var r = FakeEngine()
            var now = Place()
            var entered: Place?
            var origin: Place?
            var trace: [String] = []
            r.isSlow = round % 3 != 0
            r.s.options.editsInPlace = true
            var isChoosing: Bool { !r.s.segments.isEmpty }
            func kana(_ s: [Segment]) -> String { FakeEngine.kana(s.map(\.surface).joined()) }
            /// 入力位置を、選択中の文節の直後にする
            func walk() {
                let text = FakeEngine.kana(r.text)
                let all = r.s.segments
                let i = r.s.focus
                now =
                    isChoosing && i < all.count - 1
                    ? Place(left: text + kana(Array(all[...i])), right: kana(Array(all[(i + 1)...])), done: now.done)
                    : Place(left: now.text, right: "", done: now.done)
            }
            /// 編集中の文節の両端からカーソルまでの文字数
            var room: (left: Int, right: Int) {
                // 変換後の形を表示中なら、↑ でかなに戻して数える
                var c = r.s
                if c.isOpen, !c.preedit.selection.isEmpty { _ = c.handle(.up) }
                let p = c.preedit
                let f = p.focused ?? 0..<0
                return (p.selection.lowerBound - f.lowerBound, f.upperBound - p.selection.lowerBound)
            }
            /// 入力位置を、先頭から n 文字目の後ろにする
            func place(_ n: Int) {
                now = Place(left: String(now.text.prefix(n)), right: String(now.text.dropFirst(n)), done: now.done)
            }
            func press(_ k: Key) {
                let wasChoosing = isChoosing
                let before = now
                let wasEditing = r.s.isEditing
                r.key(k)
                trace.append("<\(k)>")
                for _ in 0..<3 where r.s.isWaiting { r.answer { dice.roll($0) } }
                if r.s.isWaiting { r.fire(.wait) }
                if !wasChoosing, isChoosing { entered = before }
                if !wasChoosing, !wasEditing, r.s.isOpen { origin = before }
            }
            for _ in 0..<80 {
                let wasChoosing = isChoosing
                let wasInside = r.s.isEditing
                switch dice.roll(24) {
                case 0...6:
                    let t = syllables[dice.roll(syllables.count)]
                    r.type(t)
                    trace.append(t)
                    now.left += RomajiBuffer(typing: t, fullWidthDigits: false).kana
                    if !now.right.isEmpty { inside += 1 }
                case 7...10 where r.s.isOpen, 20...23 where !r.s.isEmpty:
                    // 編集中は1文字ずつ移動し、端を越えると隣の文節の選択（⌥ なら編集）に移る
                    let isLeft = dice.roll(3) > 0
                    let isOption = dice.roll(2) == 0 || !r.s.isOpen
                    let n = now.left.count
                    let first = FakeEngine.kana(r.text).count
                    let hasRoom = r.s.isOpen ? (isLeft ? room.left : room.right) > 0 : false
                    let i = r.s.focus
                    let all = r.s.segments
                    let isAtEnd = !wasChoosing && !wasInside
                    press(isOption ? (isLeft ? .optionLeft : .optionRight) : isLeft ? .left : .right)
                    opened += isOption ? 1 : 0
                    if wasChoosing {
                        let from = first + kana(Array(all[..<i])).count
                        place(isLeft ? from + kana([all[i]]).count - 1 : from + 1)
                    } else if hasRoom || isOption, !isAtEnd || isLeft {
                        place(isLeft ? max(first, n - 1) : min(now.text.count, n + 1))
                    } else if isAtEnd {
                        place(first + FakeEngine.kana(r.s.preedit.text).count - room.right)
                    } else if isChoosing {
                        walk()
                    } else if !isLeft {
                        place(now.text.count)
                    }
                case 7...10 where !r.s.isEmpty:
                    press([.left, .left, .left, .right][dice.roll(4)])
                    if isChoosing || wasChoosing || wasInside { walk() }
                case 11 where !r.s.isEmpty:
                    // 入力位置は、変換では選んだ文節の後ろ、文字種の変更では文節の末尾になる
                    let end = r.s.isOpen ? now.left.count + room.right : nil
                    let k = turns[dice.roll(turns.count)]
                    press(k)
                    // 全文再変換（⌃A）では、選択中の文節の後ろが入力位置になる
                    if k == .whole, isChoosing {
                        walk()
                    } else if let end, !r.s.isOpen {
                        if isChoosing { walk() } else { place(end) }
                    }
                case 12 where isChoosing:
                    press([.shiftLeft, .shiftRight][dice.roll(2)])
                    press(.enter)
                    press(.left)
                    walk()
                case 13,
                    14 where !r.s.isEmpty:
                    press(.backspace)
                    if now.left.count > FakeEngine.kana(r.text).count { now.left.removeLast() }
                case 15 where !r.s.isEmpty:
                    // 選択中の文節か、入力位置の直前の連続した文字が消える
                    let i = r.s.focus
                    let all = r.s.segments
                    let done = FakeEngine.kana(r.text)
                    let open = r.s.isOpen ? room : nil
                    press(.optionBackspace)
                    let text = FakeEngine.kana(r.text + r.s.preedit.text)
                    if let open {
                        now.left.removeLast(open.left)
                        now.right.removeFirst(open.right)
                    } else if !all.isEmpty {
                        now = Place(
                            left: done + kana(Array(all[..<i])), right: kana(Array(all[(i + 1)...])), done: now.done)
                    } else {
                        guard text.hasSuffix(now.right), text.count < now.text.count || now.left.count == done.count,
                            now.left.hasPrefix(text.dropLast(now.right.count))
                        else {
                            Issue.record("⌥deleteで \(now) が \(text)\n\(trace.suffix(30).joined(separator: " "))")
                            return
                        }
                        now.left = String(text.dropLast(now.right.count))
                    }
                case 16 where wasInside:
                    press(.enter)
                    now = Place(left: now.text, right: "", done: now.done)
                    returned += 1
                    if isChoosing || r.s.isEmpty {
                        Issue.record("returnで確定した\n\(trace.suffix(30).joined(separator: " "))")
                        return
                    }
                case 17 where wasInside || isChoosing:
                    // 選択前か、直す前の文に戻る（途中で確定した場合はかなに戻るだけなので除く）
                    let want = isChoosing ? entered : origin
                    press(.escape)
                    undone += 1
                    guard let want, want.done == FakeEngine.kana(r.text).count else {
                        if !r.s.isEmpty { r.eisu() }
                        now = Place(left: FakeEngine.kana(r.text))
                        break
                    }
                    now = want
                case 18:
                    r.fire(.pause)
                    trace.append("<止まる>")
                    r.answer { dice.roll($0) }
                case 19 where dice.roll(4) == 0 && !r.s.isEmpty:
                    r.eisu()
                    trace.append("<英数>")
                    now = Place(left: now.text)
                default:
                    r.answer { dice.roll($0) }
                    trace.append("<返事>")
                }
                now.done = FakeEngine.kana(r.text).count
                if !isChoosing { origin = !r.s.isEditing ? nil : origin ?? entered }
                if r.s.isEmpty { now = Place(left: now.text, done: now.done) }
                // 停止後の表示が、そのまま英数キーで確定されること
                // 変更していない編集中の文節は、かなで表示し、元の漢字で確定するため除く
                if trace.last == "<止まる>", !r.s.isWaiting {
                    for _ in 0..<4 { r.answer { dice.roll($0) } }
                    // 応答が無ければ、変換後の形はまだ表示していない
                    var c = r
                    c.isSlow = false
                    if c.s.isEditing { c.fire(.pause) }
                    let seen = c.s.preedit
                    let same = c.s.isOpen && seen.selection.isEmpty
                    if c.s.isOpen, !seen.selection.isEmpty { closed += 1 }
                    let isRested = !r.isSlow || c.s.isOpen && !same
                    let text = c.text
                    c.eisu()
                    if isRested, !same, c.text != text + seen.text {
                        Issue.record(
                            "止まった後 \(text + seen.text)\n確定 \(c.text)\n操作 \(trace.suffix(40).joined(separator: " "))")
                        return
                    }
                }
                let shown = r.s.preedit
                let text = FakeEngine.kana(r.text + shown.text)
                if text != now.text {
                    Issue.record("打った字 \(now)\nいまの字 \(text)\n操作 \(trace.suffix(40).joined(separator: " "))")
                    return
                }
                // カーソルが入力位置にあること
                let caret = FakeEngine.kana(
                    r.text + String(decoding: Array(shown.text.utf16)[..<shown.selection.lowerBound], as: UTF16.self))
                if !isChoosing, !r.s.isOpen || shown.selection.isEmpty, caret != now.left {
                    Issue.record("打つ所 \(now)\nカーソルの前 \(caret)\n操作 \(trace.suffix(40).joined(separator: " "))")
                    return
                }
            }
        }
        // 各場面を実際に通ったことを確かめる
        #expect(inside > 1000)
        #expect(undone > 100)
        #expect(returned > 100)
        #expect(opened > 1000)
        #expect(closed > 100)
    }

    /// どのキー操作や設定変更でも、クラッシュせず、表示、選択範囲、候補の整合性が保たれること
    @Test(arguments: 0..<4) func stateStaysConsistent(_ part: Int) {
        let others: [Key] = [
            .space, .shiftSpace, .optionSpace, .enter, .tab, .shiftTab, .escape, .escape, .backspace, .backspace,
            .delete, .left, .left, .right, .up, .down, .shiftLeft, .shiftRight, .pageUp, .pageDown, .home, .end,
            .whole, .whole, .optionBackspace, .optionLeft, .optionLeft, .optionRight, .left, .right, .script(.katakana),
            .script(.roman), .script(.hiragana), .script(.wideRoman), .shiftTap, .option("[", shift: false),
            .keypad("1"),
        ]
        let letters = Array("aiueokstnhmyrwgbpdzAGcqxlf1905.,-/:'")
        let snippets = ["http:", "www.", "issue", "github", "iPhone"]
        var dice = Dice(seed: 99 + UInt64(part))
        for round in 0..<600 {
            var r = FakeEngine()
            var trace: [String] = []
            r.isSlow = dice.roll(3) == 0
            r.findsEnglish = round % 3 != 0
            r.s.options.fullWidthDigits = round % 2 == 0
            r.findsTypos = round % 4 < 2
            r.s.options.editsInPlace = round % 5 < 3
            for _ in 0..<50 {
                switch dice.roll(25) {
                case 24:
                    trace.append("<設定>")
                    switch dice.roll(5) {
                    case 0: r.s.options.editsInPlace.toggle()
                    case 1: r.s.options.fullWidthDigits.toggle()
                    case 2: r.s.options.predicts.toggle()
                    case 3: r.s.options.showsEmoji.toggle()
                    default: r.s.options.fixesTypos.toggle()
                    }
                case 0...12:
                    let c = letters[dice.roll(letters.count)]
                    trace.append(String(c))
                    r.type(String(c))
                case 13:
                    let t = snippets[dice.roll(snippets.count)]
                    trace.append(t)
                    r.type(t)
                case 14...16:
                    let k = others[dice.roll(others.count)]
                    trace.append("<\(k)>")
                    r.key(k)
                case 17, 18:
                    trace.append("<止まる>")
                    r.remember(FakeEngine.kana(r.s.preedit.text).lowercased(), then: "かきくgithubの")
                    r.fire(.pause)
                case 19, 20:
                    trace.append("<返事>")
                    r.answer { dice.roll($0) }
                    if dice.roll(4) == 0 { r.fire(.wait) }
                case 21:
                    if dice.roll(3) == 0 {
                        trace.append("<英数>")
                        r.eisu()
                    } else if dice.roll(3) == 0 {
                        trace.append("<見えたとおり>")
                        r.run(r.s.commitVisible())
                    }
                case 22:
                    if let l = r.s.lastText, r.text.hasSuffix(l) {
                        trace.append("<変換し直し>")
                        r.run(r.s.reconvertLast())
                    } else if r.s.isEmpty {
                        trace.append("<選んで変換し直し>")
                        r.run(r.s.reconvert([Word("公園", "こうえん"), Word("GitHub", "GitHub")], left: ""))
                    }
                default:
                    if dice.roll(2) == 0 {
                        trace.append("<クリック>")
                        r.run(r.s.choose(dice.roll(6)))
                    } else {
                        trace.append("<文脈>")
                        r.run(r.s.setContext(["", "前の文。", "abc"][dice.roll(3)]))
                    }
                }
                let p = r.s.preedit
                let n = p.text.utf16.count
                var bad: [String] = []
                if p.selection.lowerBound < 0 || p.selection.upperBound > n { bad.append("選択範囲") }
                if let u = r.s.popup, u.rows.isEmpty || u.offset > n || (u.selected ?? 0) >= u.rows.count {
                    bad.append("窓")
                }
                if r.s.isEmpty != p.text.isEmpty { bad.append("空の判定") }
                if !bad.isEmpty {
                    Issue.record("\(bad) 表示 \(p.text)\n操作 \(trace.suffix(25).joined(separator: " "))")
                    return
                }
            }
        }
    }
}
