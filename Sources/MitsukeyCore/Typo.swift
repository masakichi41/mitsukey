/// 入力ミスを1か所だけ直した読み（Apple の日本語入力と同じく、入力の停止時に候補として出す）
public enum Typo {
    public struct Fix: Sendable, Equatable, Codable {
        public var keys: String, reading: String
        /// 元の読みと一致する先頭と末尾の文字数
        public var head: Int, tail: Int
        /// 元の読みとの対数確率の差と、次点の直し方との差（変換エンジンが設定する）
        public var gain = 0.0, lead = 0.0
        /// reading を変換した結果（変換エンジンが設定する）
        public var words: [Word] = []
    }

    /// 短い読みは別の語と区別できないため対象外
    static let shortest = 4

    /// 直した箇所より後ろから始まる場合や、from が語の区切りでない場合は nil
    static func row(_ fix: Fix, from: Int) -> Choice? {
        guard from <= fix.head, fix.words.reading == fix.reading,
            let rest = Candidate(words: fix.words, score: 0).removingFirst(from)
        else { return nil }
        return Choice(rest.words.withTypedWidths, mark: .corrected)
    }

    /// 最後の2文節を優先し、区切りが合わなければ直した箇所の文節から始める
    static func row(_ fix: Fix, clauses: [[Word]]) -> (start: Int, row: Choice)? {
        var starts: [Int] = []
        var at = 0
        for c in clauses {
            starts.append(at)
            at += c.reading.count
        }
        for p in [starts.suffix(2).first ?? 0] + starts.reversed() + [0] {
            if let r = row(fix, from: p) { return (p, r) }
        }
        return nil
    }

    static func keys(_ fix: Fix, from: Int, fullWidthDigits: Bool) -> RomajiBuffer {
        var b = RomajiBuffer(typing: fix.keys, fullWidthDigits: fullWidthDigits)
        b.flush()
        return b.split([from, b.kana.count - from])[1]
    }

    static let neighbors: [Character: [Character]] = {
        var at: [Character: (x: Double, y: Int)] = [:]
        for (y, row) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
            for (x, c) in row.enumerated() { at[c] = (Double(x) + [0, 0.25, 0.75][y], y) }
        }
        return at.mapValues { p in at.filter { abs($1.x - p.x) <= 1.1 && abs($1.y - p.y) <= 1 && $1 != p }.keys.sorted()
        }
    }()

    public static func reading(of typed: String) -> String {
        var b = RomajiBuffer()
        typed.forEach { b.insert($0) }
        return b.kana + (b.pending == "n" ? "ん" : b.pending)
    }

    /// 英字が残る直し方は含まない
    public static func fixes(of typed: String) -> [Fix] {
        var whole = RomajiBuffer()
        typed.forEach { whole.insert($0) }
        guard !whole.isLatin else { return [] }
        let keys = Array(typed)
        let original = Array(reading(of: typed))
        // かなごとのキー入力の範囲（入力途中の子音は最後の1つとして扱う）
        var spans: [(keys: Range<Int>, kana: Int)] = []
        var at = 0
        var kana = 0
        for e in whole.elements {
            spans.append((at..<(at + e.typed.count), kana))
            at += e.typed.count
            kana += e.kana.count
        }
        if at < keys.count { spans.append((at..<keys.count, kana)) }
        guard at <= keys.count, !spans.isEmpty else { return [] }
        // 修正範囲の外に英字がある場合は、直しても英字が残る
        let strays = spans.indices.filter {
            $0 < whole.elements.count ? whole.elements[$0].isStray : whole.pending != "n"
        }

        var seen: Set<String> = [String(original)]
        var out: [Fix] = []
        /// 前後のかなだけを読み直し、残りは再利用する
        func add(_ range: Range<Int>, _ with: [Character]) {
            // ローマ字は最長4キーのため、3キー前より前のかなは変わらない
            let lo = spans.firstIndex { $0.keys.upperBound > range.lowerBound - 3 } ?? spans.count - 1
            var hi = min(
                spans.count - 1, (spans.firstIndex { $0.keys.upperBound >= range.upperBound } ?? spans.count - 1) + 1)
            var b = RomajiBuffer()
            (keys[spans[lo].keys.lowerBound..<range.lowerBound] + with
                + keys[range.upperBound..<spans[hi].keys.upperBound]).forEach { b.insert($0) }
            // 子音が残った場合は、次のかなまで読み進める
            while !b.pending.isEmpty, hi + 1 < spans.count {
                hi += 1
                keys[spans[hi].keys].forEach { b.insert($0) }
            }
            guard b.pending.isEmpty || b.pending == "n", !b.hasStrayLetters, !b.isLatin,
                strays.allSatisfy({ lo <= $0 && $0 <= hi })
            else { return }
            let r =
                original[..<spans[lo].kana] + Array(b.kana + (b.pending == "n" ? "ん" : ""))
                + (hi + 1 < spans.count ? original[spans[hi + 1].kana...] : [])
            guard seen.insert(String(r)).inserted else { return }
            let head = zip(r, original).prefix { $0 == $1 }.count
            let tail = zip(r.dropFirst(head).reversed(), original.dropFirst(head).reversed()).prefix { $0 == $1 }.count
            out.append(
                Fix(
                    keys: String(keys[..<range.lowerBound] + with + keys[range.upperBound...]), reading: String(r),
                    head: head, tail: tail))
        }
        func isKey(_ c: Character) -> Bool { c.isLetter || c == "-" }
        for i in keys.indices where isKey(keys[i]) {
            add(i..<(i + 1), [])
            if i + 1 < keys.count, keys[i + 1] != keys[i], isKey(keys[i + 1]) {
                add(i..<(i + 2), [keys[i + 1], keys[i]])
            }
            for c in neighbors[keys[i]] ?? [] { add(i..<(i + 1), [c]) }
        }
        for i in 0...keys.count {
            for c in "abcdefghijklmnopqrstuvwxyz-" { add(i..<i, [c]) }
        }
        return out
    }
}
