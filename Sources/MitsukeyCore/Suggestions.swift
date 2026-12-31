enum Suggestions {
    /// 表示できる5行のうち、最後の1行は空ける（Apple の日本語入力と同じ）
    static let limit = 4

    /// head は、2文節を対象とする場合の、前の文節の読みの長さ
    static func rows(
        visible: String, reading: String, head: Int = 0, choices: [Choice], corrected: Choice? = nil,
        predictions: [Choice] = []
    ) -> [Choice] {
        let kana = String(reading.prefix(head))
        let isHeadKana = head == 0 || visible.hasPrefix(kana)
        // 「今日は会議」に対する「きょうは会議」や、数字の幅だけの違い
        func isSmallChange(_ c: Choice) -> Bool {
            head > 0
                && (!isHeadKana && c.text.hasPrefix(kana) || Choice(c.words.map(\.withOtherDigits)).text == visible)
        }
        let others = choices.filter {
            !$0.isFirstClauseOnly && !$0.isUnlikely && $0.text != reading && !isSmallChange($0)
        }
        return ordered(others, predictions: predictions, reading: reading, first: corrected, visible: visible)
    }

    /// 候補2つ、続きの予測、残りの候補の順に並べる（語の途中では予測が先）
    /// isWhole は登録語を入力し終えた状態（その読みで始まる長い語があっても、語の途中とみなさない）
    static func ordered(
        _ ideas: [Choice], predictions: [Choice], reading: String, isWhole: Bool = false, first: Choice? = nil,
        visible: String = ""
    ) -> [Choice] {
        var seen: Set = [visible]
        func fresh(_ rows: [Choice]) -> [Choice] { rows.filter { !$0.text.isEmpty && seen.insert($0.text).inserted } }
        let top = fresh(first.map { [$0] } ?? [])
        let predicted = fresh(predictions)
        let same = fresh(ideas)
        let n = !isWhole && predicted.contains { isInsideWord($0, reading.count) } ? 0 : 2
        return Array((top + same.prefix(n) + predicted + same.dropFirst(n)).prefix(limit))
    }

    /// 「確認し」のように、語尾の途中で終わる場合も含む
    private static func isInsideWord(_ c: Choice, _ n: Int) -> Bool {
        var at = 0
        for clause in ClauseSplitter.split(c.words) {
            for (i, w) in clause.enumerated() where at < n {
                at += w.reading.count
                if at >= n {
                    return at > n || i + 1 < clause.count && w.surface.isAllHiragana && (i > 0 || w.surface.count == 1)
                }
            }
        }
        return false
    }
}
