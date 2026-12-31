/// 続きの予測から、サジェストウィンドウに出す行を選ぶ
public enum Prediction {
    /// 予測を出す確率の下限（下げると、効果よりも外れが増える）
    public static let minimumProbability = 0.5
    /// 確定した文の履歴から続きを出すための、1文字あたりの確率の下限
    public static let minimumHistoryProbability = 0.4
    /// 文節の区切りを判定するため、確率が下限を下回った後も先読みする文字数
    public static let lookahead = 5
    /// 予測を出すために必要な、減るキー入力の数（語尾だけの予測は入力したほうが早いため多くする）
    static let minimumSavedKeys = 3, minimumSavedKeysForEnding = 6

    public struct Query: Sendable, Equatable, Codable {
        /// 未確定文字列の読みとその前の文（直前の変換と同じなら、読みモデルの計算を再利用できる）
        public var reading: String, left: String
        /// サジェストの開始位置から入力した読みと、その前の文
        public var typed: String, before: String
        /// 確定した文の履歴のうち、typed で始まるもの
        public var past: [Choice]
        public init(reading: String, left: String, typed: String, before: String, past: [Choice]) {
            self.reading = reading
            self.left = left
            self.typed = typed
            self.before = before
            self.past = past
        }
    }

    /// odds は各文字まで当たる確率（text は文節の区切りを判定するため odds より長い）
    public struct Guess: Sendable, Equatable {
        public var text = "", odds: [Double] = []
        public init() {}
        public var isLong: Bool { keys(String(text.prefix(odds.count))) >= minimumSavedKeys }
    }

    /// words は typed と予測をつなげて変換した結果
    /// 長さの違う予測を並べても的中は増えないため、確率と減るキー入力の積が最大のものだけを出す
    public static func rows(_ q: Query, _ guess: Guess, words: [Word], past: [Choice]) -> [Choice] {
        let n = q.typed.count
        var best: (row: Choice, value: Double)?
        var row: [Word] = []
        var at = 0
        cutting: for clause in ClauseSplitter.split(words.withTypedWidths) {
            for (i, w) in clause.enumerated() {
                let from = at
                row.append(w)
                at += w.reading.count
                // 数値は文脈から予測できない
                if from >= n, w.surface.contains(where: \.isNumber) { break cutting }
                // 文節か入力中の語の終わりで区切る（「送り|ます」のような語尾の前は除く）
                guard at > n, at - n <= guess.odds.count,
                    i == clause.count - 1 || from <= n && w.surface.last?.isHiragana == false
                else { continue }
                let c = Choice(row)
                let value = guess.odds[at - n - 1] * Double(saved(by: c, from: n) - 1)
                if value > best?.value ?? 0 { best = (c, value) }
            }
        }
        let past = past.filter { saved(by: $0, from: n) > 0 && $0.words.reading != best?.row.words.reading }
        return (best.map { [$0.row] } ?? []) + past
    }

    /// n 文字目まで入力して選んだ場合に減るキー入力の数（少なすぎる場合は 0）
    static func saved(by c: Choice, from n: Int) -> Int {
        let rest = String(c.words.reading.dropFirst(n))
        let k = keys(rest)
        let kana = c.text.reversed().prefix(while: \.isHiragana).count
        // 「送り」に「ます」のように、語尾だけを足す候補
        let isEnding = rest.count <= kana && kana < c.text.count
        return k < (isEnding ? minimumSavedKeysForEnding : minimumSavedKeys) ? 0 : k
    }

    static func keys(_ reading: String) -> Int { RomajiBuffer(spelling: reading).typed.count }
}
