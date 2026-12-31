import Testing

@testable import MitsukeyCore

/// 乱数テスト用の変換エンジン（入力した文字と比べられるよう、かなに戻せる偽の漢字を返す）
///
/// Rig とは次の点が違うため、別の型にしている
/// - 返す内容: Rig は台本どおり、FakeEngine は読みから機械的に作る（どんな入力にも答えられる）
/// - takeBack: Rig は記録するだけで、クライアントの文と合わなくても無視する。FakeEngine は合わなければ失敗にする
/// - learn: Rig は確定ごとに分けて記録し、FakeEngine は1つにつなげる
/// - 依頼: FakeEngine は asks にすべて記録し、2台の動作を比べられるようにする
struct FakeEngine {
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

    static let lumps = ["という", "について", "ではない", "による"]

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
                ReadingStats.flat(r.count)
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
