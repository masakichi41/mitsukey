extension Session {
    // MARK: 変換の開始

    /// 句読点は別の文節に分かれる（atEnd なら句読点、それ以外は語のほうを選ぶ）
    mutating func begin(_ s: [Segment], focus f: Int, atEnd: Bool = false) {
        // 句読点は文節の選択中だけ1つの文節として扱う（Apple の日本語入力と同じ）
        let all = s + (trailing.map { [$0] } ?? []) + segmentsAfterEdit
        segments = all.flatMap(\.splittingPunctuation)
        focus =
            atEnd && trailing == nil && segmentsAfterEdit.isEmpty
            ? segments.count - 1 : all[..<max(0, f)].flatMap(\.splittingPunctuation).count
        followingCount = segmentsAfterEdit.flatMap(\.splittingPunctuation).count
        segmentsAfterEdit = []
        if let pendingSelection {
            var at = 0
            focus =
                segments.firstIndex {
                    at += $0.reading.count
                    return pendingSelection.char < at
                } ?? segments.count - 1
        }
        isConverting = true
        convertedSegments = []
        startRun()
        list = nil
        wantsList = false
        replacedSegments = []
        changing = nil
        segmentsBeforeMerge = []
    }

    /// 最初に選ぶ文節（文の途中では、←→なら編集箇所の前後、スペースなら編集箇所）
    func entry(_ count: Int, last: Bool) -> Int {
        if segmentsAfterEdit.isEmpty { return last ? count - 1 : 0 }
        if last { return max(0, editStart - 1) }
        return insertsAfterFocus ? count + (trailing == nil ? 0 : 1) : min(editStart, max(0, count - 1))
    }

    /// last なら最後、それ以外は先頭の文節を選ぶ（スペースの場合は Place を選んで置き換える）
    mutating func enter(last: Bool) -> [Effect] {
        let before = composed.text
        /// 変換を始めただけで表示が変わった場合は、スペースでも候補を進めない
        func start(_ s: [Segment], focus: Int, atEnd: Bool = false) -> [Effect] {
            begin(s, focus: focus, atEnd: atEnd)
            if composed.text != before { wantsChange = false }
            return arrive() ?? showCandidates()
        }
        if !buffer.pending.isEmpty, buffer.pending != "n", !convertsRomaji {
            let t = buffer.takePending()
            trailing = Segment(keys: t, words: [Word(t.kana, t.kana)])
        }
        buffer.flush()
        if buffer.isEmpty || isEditingKana && buffer.isLatin {
            // 削除して空になった箇所では隣の文節を選ぶだけにする
            if !segmentsAfterEdit.isEmpty, buffer.isEmpty, convertedSegments.count == editStart { wantsChange = false }
            let s =
                buffer.isEmpty
                ? convertedSegments
                : convertedSegments + [Segment(keys: buffer, words: [Word(buffer.kana, buffer.kana)])]
            return start(s, focus: entry(s.count, last: last), atEnd: last)
        }
        if convertsRomaji || isMixedCurrent {
            if let p = mixedPieces {
                return start(
                    convertedSegments + p, focus: entry(convertedSegments.count + p.count, last: last), atEnd: last)
            }
            // ←→は表示どおり、スペースはローマ字のまま（ittannq2no）の文節にする
            if answeredKeys == buffer.typed || buffer.isLatin {
                return start(
                    convertedSegments + [
                        Segment(keys: buffer, words: [Word(insertsAfterFocus ? runText : buffer.typed, buffer.kana)])
                    ],
                    focus: segmentsAfterEdit.isEmpty
                        ? convertedSegments.count : entry(convertedSegments.count + 1, last: last))
            }
            return startWait(.enter(last: last)) + askKeys()
        }
        guard let c = conversion(buffer.kana) else {
            let asks = ask(buffer.kana)
            return asks + startWait(.enter(last: last))
        }
        let p = pieces(c, of: buffer)
        if wantsChange {
            let (from, whole) = scope(buffer.kana)
            guard let all = conversions[whole] else { return askWhole(whole) + startWait(.enter(last: last)) }
            let found = place(in: all, (isPaused ? seen() : convertedSegments + p)[from...], from)
            // 入力中はかなで表示していた語を漢字にするだけにし、停止後は文全体を見直す
            if !isPaused, found?.isRegistered != true, let i = changed(p) {
                return start(convertedSegments + p, focus: convertedSegments.count + i)
            }
            if found?.isRegistered != true, enterRereading(c, p) { return showCandidates() }
            if let found { return change(found) }
            return start(convertedSegments + p, focus: from)
        }
        return start(convertedSegments + p, focus: entry(convertedSegments.count + p.count, last: last), atEnd: last)
    }

    /// Place を探す範囲の先頭（ユーザーが決めた文節や英字の次）と、その範囲の変換の依頼
    func scope(_ kana: String) -> (from: Int, whole: Asked) {
        let from = max(editStart, convertedSegments.lastIndex(where: \.isDecided).map { $0 + 1 } ?? 0)
        return (
            from,
            Asked(
                reading: convertedSegments[from...].map(\.reading).joined() + kana,
                left: context + convertedSegments[..<from].map(\.surface).joined().withPlainMarks)
        )
    }

    mutating func askWhole(_ d: Asked, isAhead: Bool = false) -> [Effect] {
        asked.insert(d).inserted ? [.convert(reading: d.reading, left: d.left, isAhead: isAhead)] : []
    }

    /// 最初のスペースで置き換える箇所（サジェストウィンドウも同じ候補を同じ順に出す）
    struct Place {
        /// clauses は convertedSegments の from 番目以降の表示どおりの文節（句読点は別の文節）
        var from: Int, clauses: [Segment], range: Range<Int>
        var before: String
        /// 優先する候補（空の場合は文節の候補から選ぶ）
        var ideas: [Choice]
        /// 変換候補のスコア差で見つけた箇所（ideas の後に文節の候補も出す）
        var isDoubt = false
        /// 候補にだけ出す登録語を入力し終えた
        var isRegistered = false
        /// サジェストウィンドウに出す
        var isShown = true
        var reading: String { clauses[range].map(\.reading).joined() }
        var text: String { clauses[range].map(\.surface).joined() }

        func rows(_ all: [Choice]) -> [Choice] {
            var seen: Set = [text]
            return (ideas + all).filter { !$0.text.isEmpty && seen.insert($0.text).inserted }
        }
    }

    /// 表示どおりの文節（入力途中の子音は除く）
    func seen() -> [Segment] {
        var s = self
        if !s.buffer.pending.isEmpty, s.buffer.pending != "n" { _ = s.buffer.takePending() }
        return s.visibleSegments()
    }

    /// 登録語、スコア差の小さい箇所、英語のつづりや記号の順に探す
    /// 見つからない場合は、有力でない箇所も isShown を false にして返す
    func place(in c: Conversion, _ segments: ArraySlice<Segment>, _ from: Int) -> Place? {
        let clauses = segments.flatMap(\.splittingPunctuation)
        let all = clauses.map(\.words)
        func isMark(_ i: Int) -> Bool { clauses[i].surface.allSatisfy(\.isBreakPunctuation) }
        func trimmed(_ d: Doubt.Place) -> Doubt.Place? {
            var d = d
            while d.range.count > 1, isMark(d.range.upperBound - 1) {
                d.range = d.range.lowerBound..<(d.range.upperBound - 1)
            }
            let reading = clauses[d.range].map(\.reading).joined()
            // 「を」に同音語はない
            guard reading != "を" else { return nil }
            d.ideas = d.ideas.compactMap { w in
                var w = w
                while w.reading.count > reading.count, w.last!.surface.allSatisfy(\.isBreakPunctuation) {
                    w.removeLast()
                }
                return w.reading.count == reading.count ? w : nil
            }
            return d
        }
        var doubt = Doubt.find(all, in: c.candidates).flatMap(trimmed)
        // 続けた記号（！！！）があれば、「すごい」と「スゴイ」のような表記だけの違いは除く
        if c.hints.contains(where: { $0.kind == .marks }) {
            doubt = Doubt.find(all, in: c.candidates, ignoresKana: true).flatMap(trimmed)
        } else if let d = doubt, d.gap > Doubt.suggestionGap {
            // スコア差が大きい場合は、カタカナ語をひらがなにするだけの候補（こみっと）を除く
            doubt =
                Doubt.find(all, in: c.candidates, ignoresKana: true).flatMap(trimmed)
                ?? .init(range: d.range, ideas: [], gap: d.gap)
        }
        let hints = c.hints.compactMap { h in
            Doubt.find(all, in: [h], includesSigns: true).flatMap(trimmed).map {
                (kind: h.kind, range: $0.range, ideas: $0.ideas)
            }
        }
        func made(_ range: Range<Int>, isDoubt: Bool = false) -> Place {
            func of(_ k: Candidate.Kind) -> [Choice] {
                hints.filter { $0.kind == k && $0.range == range }.flatMap(\.ideas).map { Choice($0) }
            }
            let ideas =
                doubt.map {
                    $0.range == range && (isDoubt || $0.gap <= Doubt.candidateGap) ? $0.ideas.map { Choice($0) } : []
                }
                ?? []
            return Place(
                from: from, clauses: clauses, range: range,
                before: (convertedSegments[..<from] + clauses[..<range.lowerBound]).map(\.surface).joined(),
                ideas: of(.registered) + of(.english) + (isDoubt ? ideas + of(.spelling) : of(.spelling) + ideas)
                    + of(.marks) + of(.symbol), isDoubt: isDoubt)
        }
        if let h = hints.first(where: { $0.kind == .registered }) {
            var p = made(h.range)
            p.isRegistered = true
            return p
        }
        // 入力途中の語は除く（1語だけの入力で漢字を控えている「はし」などは漢字を出す）
        let hidesKanji = from - editStart + clauses.count == 1 && c.candidates.first?.surface != clauses[0].surface
        let isHalf = isHalfTyped && !hidesKanji && doubt?.range.lowerBound == clauses.count - 1
        if let doubt, doubt.gap <= Doubt.suggestionGap, !isHalf, !doubt.ideas.isEmpty {
            return made(doubt.range, isDoubt: true)
        }
        // 英語のつづりは末尾の2文節だけを対象にする
        let words = clauses.indices.filter { !isMark($0) }.suffix(2)
        if let h = hints.first(where: {
            $0.kind == .symbol || $0.kind == .english && $0.range.lowerBound >= words.first ?? 0
        }) {
            return made(h.range)
        }
        // 「すごい！！！」は、迷う箇所がなければ「凄い」より「❗❗❗」を優先する
        if doubt.map({ $0.gap > Doubt.suggestionGap }) ?? true, let h = hints.first(where: { $0.kind == .marks }) {
            var p = made(h.range)
            p.isShown = false
            return p
        }
        // ほかの候補（し手）が有力でなければ、カタカナ語のつづり（commit）を優先する
        if doubt.map({ $0.gap > Doubt.candidateGap }) ?? true,
            let h = hints.first(where: { $0.kind == .spelling && $0.range.lowerBound >= words.first ?? 0 })
        {
            var p = made(h.range)
            p.isShown = false
            return p
        }
        return doubt.map {
            var p = made($0.range, isDoubt: true)
            p.isShown = false
            return p
        }
    }

    /// 最後の語が入力途中らしい（読みモデルが文末も助詞も予測していない）
    var isHalfTyped: Bool {
        guard let n = conversion(pausedReading)?.stats?.next.last else { return false }
        return n.end < -6 && n.particle < 0.15
    }

    /// 変換結果と表示が異なる最後の文節（かなのまま表示していた語など）
    func changed(_ p: [Segment]) -> Int? {
        guard text(upTo: buffer.kana.count) != p.map(\.surface).joined() else { return nil }
        var at = 0
        var found = 0
        for (i, x) in p.enumerated() {
            let to = at + x.reading.count
            if String(text(upTo: to).dropFirst(text(upTo: at).count)) != x.surface { found = i }
            at = to
        }
        return found
    }

    /// 「nn」の別の読み方が次点なら置き換える（tanni の「単位」→「単に」）
    mutating func enterRereading(_ c: Conversion, _ p: [Segment]) -> Bool {
        // スコア差が大きい読み方は語として成立していない（日本の → 日本お）
        guard let other = c.rereading, let top = c.candidates.first, top.score - other.score < Self.clearLead,
            let b = buffer.reread(as: other.reading), b.kana == other.reading,
            c.candidates.dropFirst().allSatisfy({ $0.score < other.score })
        else { return false }
        let q = pieces(Conversion(reading: other.reading, candidates: [other], stats: nil), of: b)
        // 読みが変わった箇所だけを置き換え、前後の同じ文節は残す
        let front = zip(p, q).prefix { $0.surface == $1.surface && $0.reading == $1.reading }.count
        let back = zip(p.dropFirst(front).reversed(), q.dropFirst(front).reversed()).prefix {
            $0.surface == $1.surface && $0.reading == $1.reading
        }.count
        let new = q[front..<(q.count - back)]
        guard !new.isEmpty, p.count - back > front else { return false }
        var one = join(Array(new))
        one.isChosen = true
        begin(convertedSegments + p[..<front] + [one] + p[(p.count - back)...], focus: convertedSegments.count + front)
        wantsChange = false
        return true
    }

    /// rows は表示中のサジェストウィンドウの行
    mutating func change(_ p: Place, rows: [Choice] = []) -> [Effect] {
        let old = join(Array(p.clauses[p.range]))
        var from = Choice(old.words)
        if !buffer.pending.isEmpty, buffer.pending != "n" {
            let t = buffer.takePending()
            let extra = Word(t.kana, t.kana)
            // 入力途中の子音（会議k）は候補を選ぶと捨て、↑で戻ると復元する
            if p.range.upperBound == p.clauses.count {
                from.words.append(extra)
            } else {
                trailing = Segment(keys: t, words: [extra])
            }
        }
        begin(
            convertedSegments[..<p.from] + p.clauses[..<p.range.lowerBound] + [old] + p.clauses[p.range.upperBound...],
            focus: p.from + p.range.lowerBound)
        changing = (from, p)
        guard rows.isEmpty else {
            showWindow(rowsAbove(segments[focus], shown: from), rows)
            return askList(segments[focus].reading, left: leftOfFocus)
        }
        if let first = p.ideas.first {
            segments[focus].words = first.words
            segments[focus].isChosen = true
        }
        return showCandidates()
    }
}
