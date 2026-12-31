/// 確定した文の履歴（Apple の日本語入力と同じく、続きの予測は3文節まで）
public struct Phrases: Sendable, Equatable {
    struct Phrase: Sendable, Equatable {
        let clauses: [[Word]]
        /// reading は UTF-8、starts はその中での文節の開始位置
        let reading: [UInt8], starts: [Int]
        /// 検索を開始する文節（「して|ください」の途中から始めると、無関係な文にも一致する）
        let heads: [Int]

        init(_ words: [Word]) {
            clauses = ClauseSplitter.split(words)
            reading = Array(words.reading.utf8)
            var at = 0
            starts = clauses.map { c in
                defer { at += c.reading.utf8.count }
                return at
            }
            heads = clauses.indices.filter { [clauses] i in
                i == 0 || ClauseSplitter.isPhraseBoundary(clauses[i - 1].last!, clauses[i][0])
            }
        }
    }

    /// 覚える文の数（増やしても、的中より外れが増える）
    static let maximumCount = 1000
    /// 予測を始める読みの文字数（短いほど外れが多い）
    static let minimumReadingLength = 4
    private static let maximumClauses = 3

    /// 古い順
    private(set) var all: [Phrase] = []

    public init() {}

    /// 句読点と、かなのまま確定した箇所で分けて記録する
    public mutating func add(_ learned: [Learned]) {
        for s in learned.split(whereSeparator: { !$0.isConverted || $0.surface.allSatisfy("、。，．！？!?".contains) }) {
            add(Phrase(s.map { Word($0.surface, $0.reading) }))
        }
    }

    /// 削除した文と元の位置を返す
    mutating func remove(containing word: Word) -> [(at: Int, phrase: Phrase)] {
        let found = all.enumerated().filter { Self.has($1.clauses.flatMap(\.self), word) }.map { (at: $0, phrase: $1) }
        for i in found.map(\.at).reversed() { all.remove(at: i) }
        return found
    }

    /// 語は文節の区切りで分割されていることがあるため、つなげて比べる
    private static func has(_ words: [Word], _ word: Word) -> Bool {
        words.indices.contains { i in
            var surface = ""
            var reading = ""
            for w in words[i...] {
                surface += w.surface
                reading += w.reading
                if reading.count >= word.reading.count { break }
            }
            return surface == word.surface && reading == word.reading
        }
    }

    mutating func put(back found: [(at: Int, phrase: Phrase)]) {
        for f in found { all.insert(f.phrase, at: min(f.at, all.count)) }
        if all.count > Self.maximumCount { all.removeFirst(all.count - Self.maximumCount) }
    }

    public mutating func add(_ newer: Phrases) { newer.all.forEach { add($0) } }

    private mutating func add(_ phrase: Phrase) {
        // 短すぎて検索できない文と、保存時の区切り文字を含む文は記録しない
        guard phrase.reading.count > Self.minimumReadingLength * 3,
            !phrase.clauses.joined().contains(where: {
                ($0.surface + $0.reading).unicodeScalars.contains { $0.value < 0x20 }
            })
        else { return }
        all.append(phrase)
        if all.count > Self.maximumCount { all.removeFirst(all.count - Self.maximumCount) }
    }

    /// 1つの文から短い候補と3文節までの長い候補を取り出し、頻度と新しさの順に並べる
    public func continuing(_ typed: String, limit: Int, without: [Word] = []) -> [[Word]] {
        guard typed.count >= Self.minimumReadingLength else { return [] }
        let typed = Array(typed.utf8)
        var found: [String: (words: [Word], count: Int, last: Int)] = [:]
        var going = 0
        var ended = 0
        for (i, p) in all.enumerated() {
            guard let from = p.heads.first(where: { p.reading[p.starts[$0]...].starts(with: typed) }) else { continue }
            // 1文字だけ増える候補は、入力したほうが早いため除く（かな1文字は3バイト）
            let short = p.starts[from] + typed.count + 3
            guard p.reading.count > short else {
                ended += 1
                continue
            }
            going += 1
            let next = p.starts.firstIndex { $0 > short } ?? p.clauses.count
            for end in Set([next, max(next, min(from + Self.maximumClauses, p.clauses.count))]) {
                let words = p.clauses[from..<end].flatMap(\.self)
                let text = words.surface
                if without.contains(where: { Self.has(words, $0) }) { continue }
                found[text] = (words, (found[text]?.count ?? 0) + 1, i)
            }
        }
        // 文が終わることのほうが多ければ、続きを出さない
        guard going > ended else { return [] }
        return found.values.sorted {
            ($1.count, $1.last, $0.words.reading.count) < ($0.count, $0.last, $1.words.reading.count)
        }.prefix(limit).map(\.words)
    }

    // MARK: 保存

    /// 1行に1文、表記と読みの組をタブで区切る
    public init(utf8 text: some Sequence<UInt8>) {
        // 文字単位よりバイト単位の分割のほうが速い
        for line in Array(text).split(separator: UInt8(ascii: "\n")) {
            let f = line.split(separator: UInt8(ascii: "\t"), omittingEmptySubsequences: false).map {
                String(decoding: $0, as: UTF8.self)
            }
            guard f.count.isMultiple(of: 2), !f.contains(where: { $0.isEmpty || $0.contains("\u{FFFD}") }) else {
                continue
            }
            add(Phrase(stride(from: 0, to: f.count, by: 2).map { Word(f[$0], f[$0 + 1]) }))
        }
    }

    public var text: String {
        all.map { $0.clauses.joined().flatMap { [$0.surface, $0.reading] }.joined(separator: "\t") + "\n" }.joined()
    }
}
