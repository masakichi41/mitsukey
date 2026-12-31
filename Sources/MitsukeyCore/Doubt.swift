/// 1回目のスペースとサジェストウィンドウで変更する箇所を選ぶ
/// 誤変換は最後の文節とは限らないため、文全体をほかの候補と比べる
enum Doubt {
    /// サジェストウィンドウを出すスコア差の上限（大きくすると、正しい変換でも出やすくなる）
    static let suggestionGap = 2.0
    static let candidateGap = 5.0

    /// range は文節の番号、gap は最上位の候補とのスコア差
    struct Place: Equatable {
        var range: Range<Int>, ideas: [[Word]], gap: Double
    }

    static func find(_ shown: [[Word]], in others: [Candidate], includesSigns: Bool = false, ignoresKana: Bool = false)
        -> Place?
    {
        var ends = [0]
        for c in shown { ends.append(ends.last! + c.reading.count) }
        let now = shown.flatMap { $0 }
        for (n, other) in others.enumerated() {
            // 語の区切りは候補ごとに違うため、共通の区切りごとに比べる
            let both = cuts(now).intersection(cuts(other.words)).sorted()
            guard
                let i = both.indices.dropLast().first(where: { i in
                    let a = slice(now, both[i], both[i + 1])
                    let b = slice(other.words, both[i], both[i + 1])
                    return a.surface != b.surface && !(ignoresKana && a.surface.katakana == b.surface.katakana)
                        && (includesSigns || !a.reading.allSatisfy { $0.isSign || $0.isBreakPunctuation })
                })
            else { continue }
            // 変更は文節単位のため、文節の境界まで広げる
            guard let a = both[...i].last(where: ends.contains), let b = both[(i + 1)...].first(where: ends.contains)
            else { continue }
            var seen: Set = [slice(now, a, b).surface]
            let ideas = others[n...].filter {
                ($0 == other || others[0].score - $0.score <= candidateGap) && cuts($0.words).isSuperset(of: [a, b])
            }.map { slice($0.words, a, b) }.filter { seen.insert($0.surface).inserted }
            return Place(
                range: ends.firstIndex(of: a)!..<ends.firstIndex(of: b)!, ideas: ideas,
                gap: others[0].score - other.score)
        }
        return nil
    }

    private static func cuts(_ words: [Word]) -> Set<Int> {
        var at = 0
        return Set(
            words.map {
                at += $0.reading.count
                return at
            }
        ).union([0])
    }

    private static func slice(_ words: [Word], _ from: Int, _ to: Int) -> [Word] {
        var at = 0
        return words.filter { w in
            defer { at += w.reading.count }
            return at >= from && at + w.reading.count <= to
        }
    }
}
