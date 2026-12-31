public struct Word: Sendable, Equatable, Codable, Hashable {
    public var surface: String
    /// ひらがなの読み（つづりで入力した英単語は、入力したキー）
    public var reading: String

    public init(_ surface: String, _ reading: String) {
        self.surface = surface
        self.reading = reading
    }

    var isSpelled: Bool { KeyWord(surface, keys: reading).isSpelled }

    var withOtherDigits: Word { Word(String(surface.map { $0.isNumber ? $0.withOtherWidth : $0 }), reading) }
}

extension Character {
    fileprivate var withOtherWidth: Character {
        guard let v = unicodeScalars.first?.value, unicodeScalars.count == 1, !isLetter else { return self }
        switch v {
        case 0x21...0x7E: return Character(Unicode.Scalar(v + 0xFEE0)!)
        case 0xFF01...0xFF5E: return Character(Unicode.Scalar(v - 0xFEE0)!)
        default: return self
        }
    }
}

extension [Word] {
    /// 変換エンジンは数字と記号を半角で返すことがあるため、入力時の幅に戻す
    /// 「3+4」のように英数字の直後にある記号は対象外
    var withTypedWidths: [Word] {
        var last: Character?
        return map { word in
            defer { last = word.reading.last }
            let typed = [Character](word.reading)
            var surface = [Character](word.surface)
            let from = typed.indices.filter { typed[$0].withOtherWidth != typed[$0] }
            let to = surface.indices.filter { surface[$0].withOtherWidth != surface[$0] }
            guard !from.isEmpty, from.count == to.count else { return word }
            for (i, j) in zip(from, to) where surface[j] == typed[i].withOtherWidth {
                let before = i > 0 ? typed[i - 1] : last
                if typed[i].isNumber || before.map({ $0.isASCII && ($0.isLetter || $0.isNumber) }) != true {
                    surface[j] = typed[i]
                }
            }
            return Word(String(surface), word.reading)
        }
    }
}

extension [Word] {
    public var surface: String { map(\.surface).joined() }
    public var reading: String { map(\.reading).joined() }
}

/// 文全体の変換候補
public struct Candidate: Sendable, Equatable, Codable {
    /// スコアと関係なく出す候補の種類
    /// spelling（確定済みのカタカナ語の英語表記）と marks（！！！の絵文字）だけではサジェストしない
    public enum Kind: String, Sendable, Codable { case registered, english, spelling, marks, symbol }
    public var words: [Word]
    public var score: Double
    public var kind: Kind?
    public init(words: [Word], score: Double, kind: Kind? = nil) {
        self.words = words
        self.score = score
        self.kind = kind
    }
    public var reading: String { words.reading }
    public var surface: String { words.surface }
}

public struct Conversion: Sendable, Equatable, Codable {
    public var reading: String
    /// スコアの高い順
    public var candidates: [Candidate]
    /// kind のある候補
    public var hints: [Candidate]
    public var stats: ReadingStats?
    /// 同じキー入力を別の読みで変換した候補（tanni を「単位」と読んだときの「単に」）
    public var rereading: Candidate?
    public init(
        reading: String, candidates: [Candidate], hints: [Candidate] = [], stats: ReadingStats?,
        rereading: Candidate? = nil
    ) {
        self.reading = reading
        self.candidates = candidates
        self.hints = hints
        self.stats = stats
        self.rereading = rereading
    }
}

/// 候補の一覧やサジェストの1行
public struct Choice: Sendable, Equatable, Codable {
    public enum Mark: String, Sendable, Codable { case none, corrected }
    public var words: [Word]
    public var mark = Mark.none
    /// 先頭の文節だけを置き換える候補（「公園に行く」に対する「公園に」）
    public var isFirstClauseOnly = false
    /// 先頭の候補より確率が大幅に低い候補（サジェストウィンドウには出さない）
    public var isUnlikely = false
    /// 文字種だけを変えた候補の名前（Apple の日本語入力と同じく、選んでも学習しない）
    public var scriptName: String?
    public init(_ words: [Word], mark: Mark = .none) {
        self.words = words
        self.mark = mark
    }
    public init(_ surface: String, _ reading: String) { words = [Word(surface, reading)] }
    public var text: String { words.surface }
    /// 登録語は改行を含むことがあるため、1行目だけを表示する
    public var label: String {
        text.contains(where: \.isNewline) ? text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "" : text
    }
}

extension Candidate {
    /// 語の途中で切れる場合は nil
    func removingFirst(_ n: Int) -> Candidate? {
        var at = 0
        var rest = words[...]
        while at < n, let w = rest.first {
            at += w.reading.count
            rest = rest.dropFirst()
        }
        return at == n && !rest.isEmpty ? Candidate(words: Array(rest), score: score) : nil
    }

    func prefix(_ n: Int) -> Candidate {
        var at = 0
        return Candidate(
            words: Array(
                words.prefix {
                    at += $0.reading.count
                    return at <= n
                }), score: score)
    }
}
