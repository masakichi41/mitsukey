/// 内部では常に「、。」で扱い、クライアントとの受け渡しでだけ置き換える
/// rawValue は Apple の設定（JIMPrefPunctuationTypeKey）と同じ
public enum Punctuation: Int, Sendable, CaseIterable {
    case standard, comma, period, both

    public var marks: String { shown("、。") }
    private var hasComma: Bool { rawValue & 1 != 0 }
    private var hasPeriod: Bool { rawValue & 2 != 0 }

    /// 置き換えずに表示する「、。」（登録語の文字、クライアントの既存の文字、候補で選んだ文字）
    private static let keptComma: Character = "\u{F001}", keptPeriod: Character = "\u{F002}"

    /// クライアントに渡す表記（文字数は変わらない）
    func shown(_ s: String) -> String {
        // 入力の途中で設定を戻しても、内部用の文字が外に出ないようにする
        guard self != .standard else { return s.withPlainMarks }
        return String(
            s.map { c in
                switch c {
                case "、" where hasComma: "，"
                case "。" where hasPeriod: "．"
                case Self.keptComma: "、"
                case Self.keptPeriod: "。"
                default: c
                }
            })
    }

    /// クライアントから読んだ文を内部の表記にする（「３．５」のような数値は変えない）
    public func read(_ s: String) -> String {
        guard self != .standard else { return s }
        let all = Array(s)
        return String(
            all.indices.map { i in
                if i > 0, i + 1 < all.count, all[i - 1].isNumber, all[i + 1].isNumber { return all[i] }
                switch all[i] {
                case "，" where hasComma: return "、"
                case "．" where hasPeriod: return "。"
                default: return all[i]
                }
            })
    }

    /// 元の句読点は、再変換するまでそのまま表示する
    func read(_ w: Word) -> Word { Word(String(read(kept(w.surface))), read(w.reading)) }

    /// 入力した句読点と表示が重複する候補を、もう一方の句読点に替えて選べるようにする
    func other(_ w: Word) -> Word {
        switch (w.reading, w.surface) {
        case ("、", "，") where hasComma: Word(String(Self.keptComma), w.reading)
        case ("。", "．") where hasPeriod: Word(String(Self.keptPeriod), w.reading)
        default: w
        }
    }

    static func isMark(_ c: Character) -> Bool { "、。".contains(c) || c == keptComma || c == keptPeriod }

    /// s の句読点を順に marks に置き換える（並びが違えば変えない）
    static func putting(_ marks: some Collection<Character>, into s: String) -> String {
        let places = s.indices.filter { isMark(s[$0]) }
        guard String(places.map { s[$0] }).withPlainMarks == String(marks).withPlainMarks else { return s }
        var rest = marks[...]
        return String(s.map { isMark($0) ? rest.removeFirst() : $0 })
    }

    func kept(_ s: String) -> String {
        String(s.map { $0 == "、" && hasComma ? Self.keptComma : $0 == "。" && hasPeriod ? Self.keptPeriod : $0 })
    }

    fileprivate static func plain(_ s: String) -> String {
        s.contains { $0 == keptComma || $0 == keptPeriod }
            ? String(s.map { $0 == keptComma ? "、" : $0 == keptPeriod ? "。" : $0 }) : s
    }
}

extension String {
    /// 内部用の文字を通常の「、。」に戻す（変換エンジンへの入力と学習に使う）
    var withPlainMarks: String { Punctuation.plain(self) }
}

extension Session.Options {
    /// 登録語の「、。」は、句読点の設定によらず登録どおりに表示する
    /// 登録語は文節の区切りで分割されることがあるため、つなげて比べる
    func keeping(_ words: [Word]) -> [Word] {
        guard punctuation != .standard, !literals.isEmpty else { return words }
        var out = words
        for i in words.indices {
            var whole = Word("", "")
            for j in i..<words.count {
                whole.surface += words[j].surface
                whole.reading += words[j].reading
                guard whole.reading.count <= longestLiteral else { break }
                if literals.contains(whole) {
                    for k in i...j { out[k].surface = punctuation.kept(words[k].surface) }
                    break
                }
            }
        }
        return out
    }

    func keeping(_ c: Candidate) -> Candidate {
        var c = c
        c.words = keeping(c.words)
        return c
    }
    func keeping(_ c: Choice) -> Choice {
        var c = c
        c.words = keeping(c.words)
        return c
    }

    /// つづりで登録した語はキー入力で、かなで登録した語は読みで照合する
    func keeping(_ words: [KeyWord]) -> [KeyWord] {
        guard punctuation != .standard, !literals.isEmpty else { return words }
        var out = words
        for readings in [words.map { $0.keys.lowercased() }, KeyWord.readings(words)] {
            for (i, w) in keeping(zip(out, readings).map { Word($0.surface, $1) }).enumerated() {
                out[i].surface = w.surface
            }
        }
        return out
    }
}
