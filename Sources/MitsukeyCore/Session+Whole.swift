/// 全文再変換（⌃A）
/// 「きょうはいしゃにいく」のように区切りで意味が変わる文を1回で変換し直す
extension Session {
    var isWhole: Bool { !segmentsBeforeMerge.isEmpty }

    /// カーソルの直前の文字を含む範囲をまとめる
    mutating func startWholeReconversion() -> [Effect] {
        let isEnglish = opened?.words.contains(where: \.isSpelled) == true
        let at =
            convertedSegments.reduce(0) { $0 + $1.reading.count }
            + (isEnglish ? 1 : buffer.isCursorAtEnd ? runLength : buffer.cursor + (buffer.pending == "n" ? 1 : 0))
        pendingSelection = (max(0, at - 1), nil)
        fold()
        if !isEditingKana, kanaFrom == nil, !buffer.isLatin, !buffer.kana.isEmpty, !isConverted {
            return (convertsRomaji ? askKeys() : ask(buffer.kana)) + startWait(.whole)
        }
        return gatherShown()
    }

    mutating func gatherShown() -> [Effect] {
        let isKana = isEditingKana
        if isEditingKana { buffer.moveCursorToEnd() }
        let half = !convertsRomaji && !buffer.pending.isEmpty && buffer.pending != "n" ? buffer.takePending() : nil
        var shown =
            (convertsRomaji || isMixedCurrent ? mixedPieces : nil).map { convertedSegments + $0 } ?? visibleSegments()
        // 削除でかなに戻した箇所を未変換のまま残すと、確定時に漢字に変わる
        if kanaFrom != nil {
            for i in shown.indices where shown[i].isUnresolved {
                shown[i].isUnresolved = false
                shown[i].isForgotten = true
            }
        }
        trailing = half.map { Segment(keys: $0, words: [Word($0.kana, $0.kana)]) }
        begin(shown, focus: 0)
        pendingSelection = nil
        // かなに戻した文は、複数の文節が1つにつながっている
        return mergeSegments(isUnsplit: isKana || segments[focus].isUnresolved)
    }

    /// 選択中の文節の前後で、英字を含まない文節を1つにまとめて候補を出す
    mutating func mergeSegments(isUnsplit: Bool = false) -> [Effect] {
        func isPlain(_ s: Segment) -> Bool { !s.keys.isLatin && !s.words.contains(where: \.isSpelled) }
        // editsInPlace がオフの場合、続きの入力は文末に入る
        insertsAfterFocus = options.editsInPlace
        var a = focus
        var b = focus + 1
        if isPlain(segments[focus]) {
            while a > 0, isPlain(segments[a - 1]) { a -= 1 }
            while b < segments.count, isPlain(segments[b]) { b += 1 }
        }
        guard b - a > 1 || isUnsplit && isPlain(segments[focus]) else {
            return list == nil ? showCandidates() : step(1, wraps: true)
        }
        segmentsBeforeMerge = segments[a..<b].map(\.asTyped)
        segments.replaceSubrange(a..<b, with: [join(segmentsBeforeMerge)])
        focus = a
        list = nil
        replacedSegments = []
        changing = nil
        return showCandidates()
    }

    /// 全文再変換中のキー処理（nil の場合は通常のキー処理に進む）
    mutating func handleWhole(_ key: Key) -> [Effect]? {
        switch key {
        case .whole: return step(1, wraps: true)
        case .left:
            splitMerged()
            return showCandidates()
        case .right:
            focus = splitMerged()
            return showCandidates()
        case .optionRight, .shiftLeft, .shiftRight: focus = splitMerged()
        case .optionLeft: splitMerged()
        case .home, .end, .enter, .tab, .shiftTab: if list == nil { splitMerged() }
        // 1つにまとめたまま削除や文字種の変換をする
        case .optionBackspace, .script: segmentsBeforeMerge = []
        default: break
        }
        return nil
    }

    /// 全文再変換を終えて文節に分け直し、最後の文節を選ぶ（変わらない文節は元のまま残す）
    /// 戻り値は先頭の文節の番号
    @discardableResult
    mutating func splitMerged() -> Int {
        let first = focus
        guard isWhole else { return first }
        let one = segments[first].asTyped
        let old = segmentsBeforeMerge
        segmentsBeforeMerge = []
        list = nil
        wantsList = false
        var parts = old
        if one.isForgotten || one.words.reading != one.reading {
            // 全体をひらがなやカタカナにした場合
            parts = [one]
        } else if one.surface != old.map(\.surface).joined() {
            var starts: [Int: Segment] = [:]
            var at = 0
            for s in old {
                starts[at] = s
                at += s.reading.count
            }
            at = 0
            let clauses = ClauseSplitter.split(one.words)
            parts = zip(one.keys.split(clauses.map(\.reading.count)), clauses).flatMap {
                Segment(keys: $0, words: $1).splittingPunctuation
            }.map { s in
                defer { at += s.reading.count }
                if let same = starts[at], same.surface == s.surface, same.reading == s.reading { return same }
                var s = s
                s.isChosen = true
                return s
            }
        }
        segments.replaceSubrange(first...first, with: parts)
        focus = first + parts.count - 1
        return first
    }
}
