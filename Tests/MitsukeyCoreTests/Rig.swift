import Foundation

@testable import MitsukeyCore

/// 台本どおりに変換結果を返すテスト用の変換エンジン（応答の順番と遅延も操作できる）
struct Rig {
    var s = Session()
    /// 読みの途中までなら、入力し終えた語だけを漢字にする
    var sentence: [Word] = []
    var lists: [String: [String]] = [:]
    var inserted: [String] = []
    var learned: [[Learned]] = []
    var takenBack: [String] = []
    var timers: [(MitsukeyCore.Timer, Int)] = []
    /// true の間は依頼を pending にため、answer() で返す
    var isSlow = false
    var pending: [Effect] = []

    init(_ sentence: String = "", _ lists: [String: [String]] = [:]) {
        s.judge.showsAll = true
        self.lists = lists
        self.sentence = Self.words(sentence)
    }

    /// 書式: 今日/きょう は 公園/こうえん
    static func words(_ script: String) -> [Word] {
        script.split(separator: " ").map { w in
            let p = w.split(separator: "/").map(String.init)
            return Word(p[0], p.count > 1 ? p[1] : p[0])
        }
    }

    /// 台本を使わず、読みを3文字ずつに区切ってカタカナにする
    var isKatakana = false
    /// クライアントに入った文字
    var text = ""

    func convert(_ reading: String) -> [Word] {
        if isKatakana {
            let r = Array(reading)
            return stride(from: 0, to: r.count, by: 3).map {
                let s = String(r[$0..<min($0 + 3, r.count)])
                return Word(s.katakana, s)
            }
        }
        // 確定で先頭が外れた後の読みにも応じられるよう、文の途中からも探す
        for start in sentence.indices {
            var rest = Substring(reading)
            var out: [Word] = []
            for w in sentence[start...] where !rest.isEmpty {
                if rest.hasPrefix(w.reading) {
                    out.append(w)
                    rest = rest.dropFirst(w.reading.count)
                } else {
                    break
                }
            }
            guard !out.isEmpty else { continue }
            if rest.isEmpty { return out }
            let next = sentence[(start + out.count)...].first
            if let next, next.reading.hasPrefix(rest) { return out + [Word(String(rest), String(rest))] }
        }
        return [Word(reading, reading)]
    }

    func isKnown(_ reading: String) -> Bool {
        sentence.indices.contains { i in
            let rest = Array(sentence[i...]).reading
            return rest.hasPrefix(reading) || reading.hasPrefix(rest)
        }
    }

    /// 読みごとの候補を、語の区切りつきで指定する（先頭の ? は見込みの低い候補）
    var choices: [String: [String]] = [:]
    func list(_ reading: String) -> [Choice] {
        if let c = choices[reading] {
            return c.map {
                var x = Choice(Self.words($0.replacing("?", with: "")))
                x.isUnlikely = $0.hasPrefix("?")
                return x
            }
        }
        if let l = lists[reading] { return l.map { Choice($0, reading) } }
        return [Choice(convert(reading))]
    }

    mutating func run(_ effects: [Effect]) {
        for e in effects {
            switch e {
            case .insert(let t):
                inserted.append(t)
                text += t
            case .takeBack(let t):
                takenBack.append(t)
                if text.hasSuffix(t) { text.removeLast(t.count) }
            case .learn(let w): learned.append(w)
            case .timer(let t, let token): timers.append((t, token))
            default: if isSlow { pending.append(e) } else { reply(e) }
            }
        }
    }

    mutating func reply(_ e: Effect) {
        switch e {
        case .convert(let asked, let left, _, let readings):
            // 台本にある読み方があれば、そちらで変換する
            let r = isKnown(asked) ? asked : readings.first(where: isKnown) ?? asked
            let ideas = others[r] ?? lists[r]?.map { [Word($0, r)] } ?? []
            run(
                s.converted(
                    Conversion(
                        reading: r,
                        candidates: [Candidate(words: convert(r), score: 0)]
                            + ideas.map { Candidate(words: $0, score: -gap) }, hints: hints[r] ?? registered(r),
                        stats: stats(r.count),
                        rereading: rereading[r].map { Candidate(words: Self.words($0), score: 1 - lead) }),
                    asked: asked, left: left))
        case .list(let r, let left): run(s.listed(list(r), reading: r, left: left))
        case .convertKeys(let asked, let left, let others):
            // 台本にある読み方のキー入力があれば、そちらで変換する
            let k =
                keyWords[asked] == nil
                ? others.first { k in keyWords[k] != nil || likelyKeys.contains(where: k.contains) } ?? asked : asked
            run(s.convertedKeys(keyWords[k] ?? spotWords(k), keys: k, asked: asked, left: left))
        case .correct(let k, let left):
            guard let f = fixes[k].map({ Self.fix(k, $0.keys, Self.words($0.words)) }) ?? fixer?(k) else { break }
            offered.append((k, f.keys))
            run(s.corrected(f, keys: k, left: left))
        case .predict(let q): run(s.predicted(predicts?(q) ?? q.past, for: q))
        default: break
        }
    }
    /// 指定しなければ、以前に確定した文の続きをそのまま返す
    var predicts: ((Prediction.Query) -> [Choice])?
    /// 読みごとの、もう一方の読み方（「そんあ」と「そんな」）での変換結果
    var rereading: [String: String] = [:]
    /// 選んだ読み方と、もう一方の読み方の点差
    var lead = 0.0
    /// 読みごとの2番目以降の候補（指定しなければ lists と同じ）
    var others: [String: [[Word]]] = [:]
    /// 1番目の候補との点差
    var gap = 0.0
    /// 読みごとの、点数に関係なく出す候補（指定しなければ、候補にだけ出す登録語）
    var hints: [String: [Candidate]] = [:]
    private func registered(_ r: String) -> [Candidate] {
        guard let own = s.options.listed.filter(r.hasSuffix).max(by: { $0.count < $1.count }),
            let word = lists[own]?.first
        else { return [] }
        return [
            Candidate(
                words: (own == r ? [] : convert(String(r.dropLast(own.count)))) + [Word(word, own)], score: 0,
                kind: .registered)
        ]
    }
    static func hint(_ kind: Candidate.Kind, _ script: String) -> Candidate {
        Candidate(words: words(script), score: 0, kind: kind)
    }
    /// 最後の語が入力途中に見える状態にする
    var isHalfTyped = false
    var keyWords: [String: [KeyWord]] = [:]
    /// 英語まじりの変換で、これを含むキー入力の読み方を選ぶ
    var likelyKeys: [String] = []
    /// キー入力ごとの訂正（訂正後のキー入力と変換結果）で、無ければ fixer を使う
    var fixes: [String: (keys: String, words: String)] = [:]
    var fixer: ((String) -> Typo.Fix?)?
    /// 返した訂正の、元のキー入力と訂正後のキー入力
    var offered: [(keys: String, fixed: String)] = []

    static func fix(_ typed: String, _ keys: String, _ words: [Word]) -> Typo.Fix {
        let a = Array(Typo.reading(of: typed))
        let b = Array(Typo.reading(of: keys))
        let head = zip(a, b).prefix { $0 == $1 }.count
        let tail = zip(a.dropFirst(head).reversed(), b.dropFirst(head).reversed()).prefix { $0 == $1 }.count
        return Typo.Fix(keys: keys, reading: String(b), head: head, tail: tail, gain: 20, lead: 10, words: words)
    }
    /// キー入力の中から見つけて英語にする語（間の日本語はカタカナにする）
    var english: [String: String] = [:]
    func spotWords(_ keys: String) -> [KeyWord] {
        var out: [KeyWord] = []
        var rest = Substring(keys)
        var plain = ""
        func flush() {
            if !plain.isEmpty {
                let w = KeyWord("", keys: plain)
                out.append(KeyWord(w.kana.katakana, keys: plain))
                plain = ""
            }
        }
        while !rest.isEmpty {
            if let w = english.keys.first(where: rest.hasPrefix) {
                flush()
                out.append(KeyWord(english[w]!, keys: w))
                rest = rest.dropFirst(w.count)
            } else {
                plain.append(rest.removeFirst())
            }
        }
        flush()
        return out.contains(where: \.isLatin) && english.keys.contains(where: keys.contains) ? out : []
    }

    /// たまった依頼に順番を入れ替えて答える（5回に1回は応答しない）
    mutating func shuffleAndDrop(_ random: (Int) -> Int) {
        while !pending.isEmpty {
            let e = pending.remove(at: random(pending.count))
            if random(5) == 0 { s.unanswered(e) } else { reply(e) }
        }
    }

    mutating func answer() { while !pending.isEmpty { reply(pending.removeFirst()) } }

    @discardableResult
    mutating func key(_ k: Key) -> Bool {
        let r = s.handle(k)
        run(r.effects)
        return r.consumed
    }
    mutating func keys(_ ks: Key...) { ks.forEach { key($0) } }
    mutating func type(_ t: String) { t.forEach { key(.char($0)) } }
    /// 入力の停止
    mutating func pause() {
        for k in [MitsukeyCore.Timer.lull, .pause] {
            if let t = timers.last(where: { $0.0 == k }) { run(s.fired(k, token: t.1)) }
        }
    }
    /// 漢字の見込みを固定し、表示の判定を有効にする
    var probability: Double? {
        didSet {
            s.judge.showsAll = false
            s.use(.always(probability!))
        }
    }
    private func stats(_ n: Int) -> ReadingStats? {
        probability == nil && !isHalfTyped
            ? nil
            : ReadingStats(
                next: .init(repeating: .init(end: isHalfTyped ? -9 : 0, particle: 0, entropy: 0, best: 0), count: n),
                logp: .init(repeating: 0, count: n))
    }
    mutating func expireWait() { if let t = timers.last(where: { $0.0 == .wait }) { run(s.fired(.wait, token: t.1)) } }
    mutating func eisu() {
        run(s.prepareToCommit().effects)
        run(s.commitAll())
    }
    var marks: [Choice.Mark] { s.popup?.rows.map(\.mark) ?? [] }

    /// 書式: 今日は|[公園に]|行く
    var shown: String { s.preedit.parts.map { $0.isFocused ? "[\($0.text)]" : $0.text }.joined(separator: "|") }
    var caret: Range<Int> { s.preedit.selection }
    var rows: [String] { visible.map { $0.replacing("*", with: "") } }
    /// 表示中の行（選択中の行には * が付く）
    var visible: [String] { s.popup?.visibleTexts ?? [] }
    var chosen: String? { s.popup.flatMap { p in p.selected.map { p.rows[$0].text } } }
}

extension JudgeWeights {
    /// どの漢字にも同じ見込みを返す
    static func always(_ p: Double) -> JudgeWeights {
        JudgeWeights(mean: [], scale: [], hidden: [], out: [log(p / (1 - p))])
    }
}

extension String {
    /// 英字や半角カタカナに変換された文字をひらがなに戻す（入力した文字と比べるため）
    var typedBack: String {
        let wide = applyingTransform(.fullwidthToHalfwidth, reverse: true)!
        let ascii = String(
            String.UnicodeScalarView(
                wide.unicodeScalars.map {
                    (0xFF01...0xFF5E).contains($0.value) ? Unicode.Scalar($0.value - 0xFEE0)! : $0
                }))
        var out = ""
        var run = RomajiBuffer()
        for c in ascii {
            // 「のっ|きょ」と区切られた「っ」は、英字では入力どおりの k になる
            if c.isASCII {
                run.insert(c)
            } else {
                out += run.kana + (["t", "k"].contains(run.pending) ? "っ" : run.pending) + String(c)
                run = RomajiBuffer()
            }
        }
        return (out + run.kana + run.pending).hiragana
    }
}
