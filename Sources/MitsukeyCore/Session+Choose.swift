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

    func offset(of i: Int) -> Int { segments[..<i].reduce(0) { $0 + $1.surface.utf16.count } }
    var leftOfFocus: String { context + segments[..<focus].map(\.surface).joined().withPlainMarks }

    /// 選択中の文節の候補を表示する
    mutating func showCandidates() -> [Effect] {
        replacedSegments = []
        guard let l = listOfFocus() else {
            wantsList = true
            return askList(segments[focus].reading, left: leftOfFocus)
        }
        wantsList = false
        list = l
        // スペースを押しても表示が変わらないのを防ぐ（文頭の括弧は除く）
        let now = segments[focus].surface
        let isOnly =
            segments.count - followingCount - editStart == 1 && !segments[focus].keys.isLatin
            && !segments[focus].words.contains(where: \.isSpelled)
        if wantsChange,
            changing?.place.ideas.isEmpty
                ?? (isOnly || now.isAllHiragana
                    || now.allSatisfy { $0.isSign || $0.isBreakPunctuation }
                        && !(segments.count > 1 && now.allSatisfy(\.isBracket)))
        {
            select(l.first)
        }
        wantsChange = false
        list!.top = max(0, list!.selected! - (isWhole ? 0 : 1))
        return []
    }

    /// 英単語を含む文節では、変換候補の代わりに大文字と小文字の違いを並べる
    func listOfFocus() -> Popup? {
        let s = segments[focus]
        let reading = s.reading
        guard
            let below = spelledRows(s)
                ?? lists[Asked(reading: reading, left: leftOfFocus)].map({
                    $0 + (isWhole ? [] : [Choice(reading.katakana, reading)])
                })
        else { return nil }
        if let (from, place) = changing, place.reading == reading {
            let above = rowsAbove(s, shown: from)
            let rows = place.rows(below)
            let i = rows.firstIndex { $0.text == s.surface }.map { above.count + $0 }
            return Popup(
                rows: above + rows, selected: i ?? above.count - 1, first: above.count, offset: offset(of: focus))
        }
        let above = rowsAbove(s, shown: Choice(s.words))
        return Popup(
            rows: above + unique(below).filter { $0.text != s.surface }, selected: above.count - 1, first: above.count,
            offset: offset(of: focus))
    }

    /// 候補の上に隠れる行（半角英字、全角英字、半角カタカナ、カタカナ、ひらがな、表示中の変換）
    func rowsAbove(_ s: Segment, shown: Choice) -> [Choice] {
        if s.words.contains(where: \.isSpelled) { return [shown] }
        let typed = s.keys.keystrokes(in: 0..<s.reading.count)
        let kana = Script.allCases.reversed().map { x in
            var c = Choice(x.text(reading: s.reading, typed: typed), s.reading)
            c.scriptName = x.name
            return c
        }
        return unique(kana).filter { $0.text != shown.text } + [shown]
    }

    func spelledRows(_ s: Segment) -> [Choice]? {
        guard let i = s.words.firstIndex(where: \.isSpelled) else { return nil }
        return unique(
            [Choice(s.words)]
                + KeyWord.variants(s.words[i].reading).map { v in
                    var w = s.words
                    w[i].surface = v
                    return Choice(w)
                })
    }

    func unique(_ rows: [Choice]) -> [Choice] {
        var seen = Set<String>()
        return rows.filter { !$0.text.isEmpty && seen.insert($0.text).inserted }
    }

    public mutating func listed(_ choices: [Choice], reading: String, left: String) -> [Effect] {
        // 記号だけの読みは全角と半角の両方を候補に残す
        let isSigns = reading.allSatisfy(\.isSign)
        var rows =
            choices.isEmpty
            ? [Choice(reading, reading)]
            : choices.map {
                var c = $0
                if !isSigns { c.words = c.words.withTypedWidths }
                return c
            }
        // 数字を含む場合は全角と半角のもう一方を2番目に出す（Apple の日本語入力と同じ）
        rows = rows.map {
            var c = options.keeping($0)
            c.words = c.words.map(options.punctuation.other)
            return c
        }
        let other = Choice(rows[0].words.map(\.withOtherDigits))
        if other != rows[0] { rows.insert(other, at: 1) }
        lists[Asked(reading: reading, left: left)] = rows.map { keepingMarksThere($0, reading: reading, left: left) }
        var effects: [Effect] = []
        if wantsSuggestion { effects += suggest() }
        if isConverting, wantsList, reading == segments[focus].reading, left == leftOfFocus {
            effects += showCandidates()
        }
        return effects + proceed()
    }

    /// 再変換の対象にあった「、。」を保つ（left にある句読点の数で位置を合わせる）
    private func keepingMarksThere(_ c: Choice, reading: String, left: String) -> Choice {
        let from = left.dropFirst(context.count).count(where: Punctuation.isMark)
        let n = reading.count(where: Punctuation.isMark)
        guard n > 0, from + n <= originalMarks.count else { return c }
        var c = c
        var rest = Substring(Punctuation.putting(originalMarks[from..<(from + n)], into: c.text))
        for i in c.words.indices {
            let k = c.words[i].surface.count
            c.words[i].surface = String(rest.prefix(k))
            rest = rest.dropFirst(k)
        }
        return c
    }

    // MARK: 文節と候補の選択

    mutating func handleConverting(_ key: Key) -> [Effect] {
        let isOpen = list != nil
        // 候補が届く前に→などを押した場合に、移動先の文節が変わるのを防ぐ
        if key != .space { wantsChange = false }
        if isWhole, let effects = handleWhole(key) { return effects }
        switch key {
        case .whole: return mergeSegments()
        case .space: return step(1, wraps: true)
        case .shiftSpace: return step(-1)
        case .down, .up: return isOpen ? step(key == .down ? 1 : -1) : showCandidates()
        case .pageDown, .pageUp: return isOpen ? [] : showCandidates()
        case .tab, .shiftTab: return isOpen ? step(key == .tab ? 1 : -1) : commit(segments)
        case .left: return move(to: focus - 1)
        case .right: return move(to: focus + 1)
        case .optionLeft, .optionRight:
            segments = segments.map(\.asTyped)
            let from = segments[..<focus].reduce(0) { $0 + $1.reading.count }
            return unfold(at: key == .optionLeft ? from + segments[focus].reading.count - 1 : from + 1)
        case .home:
            if isOpen {
                select(0)
                return []
            }
            return move(to: 0)
        case .end:
            if isOpen {
                select(list!.rows.count - 1)
                return []
            }
            return move(to: segments.count - 1)
        case .shiftLeft: return resize(-1)
        case .shiftRight: return resize(1)
        case .enter:
            // 候補の表示中は閉じるだけにし、次の return で確定する
            if list != nil {
                list = nil
                segments = segments.map(\.asTyped)
                return []
            }
            // 文の途中でスペースから変換した場合はまだ確定しない
            return followingCount > 0 && !insertsAfterFocus ? returnToEnd() : commit(segments)
        case .escape: return stateBeforeConversion.map { restore($0) } ?? revertAll(segments)
        case .backspace:
            resume()
            return deleteBackward()
        case .optionBackspace:
            if isAtLast { segments.removeSubrange((focus + 1)...) }
            insertsAfterFocus = true
            resume()
            return deleteClause()
        case .delete: return clear()
        case .script(let s):
            segments[focus] = transliterated([segments[focus]], s)
            list = nil
            wantsList = false
            replacedSegments = []
            return []
        case .char(let c), .keypad(let c):
            if list?.isFull == true, let n = c.wholeNumberValue, (1...9).contains(n) { return choose(numbered: n) }
            resume()
            return handleComposing(key)
        case .option, .optionSpace:
            resume()
            return handleComposing(key)
        case .shiftTap: return []
        }
    }

    /// 末尾に残した入力途中の子音は文節に数えない
    var isAtLast: Bool { segments[(focus + 1)...].allSatisfy(\.keys.isHalfTyped) }

    /// 文節の選択を終えて続きの入力に戻る
    mutating func resume() {
        splitMerged()
        let all = segments.map(\.asTyped)
        let n = !insertsAfterFocus ? followingCount : isAtLast ? 0 : all.count - 1 - focus
        convertedSegments = Array(all.dropLast(n))
        segmentsAfterEdit = Array(all.suffix(n))
        editStart = segmentsAfterEdit.isEmpty ? 0 : insertsAfterFocus ? convertedSegments.count : editStart
        stateBeforeEdit = segmentsAfterEdit.isEmpty ? nil : stateBeforeEdit ?? stateBeforeConversion
        isConverting = false
        segments = []
        list = nil
        wantsList = false
        replacedSegments = []
        changing = nil
        stateBeforeConversion = nil
        insertsAfterFocus = false
        startRun()
    }

    mutating func move(to i: Int) -> [Effect] {
        if options.editsInPlace {
            if i > focus, isAtLast { return returnToEnd() }
            insertsAfterFocus = true
        }
        let i = min(max(0, i), segments.count - 1)
        let isMoving = i != focus
        segments = segments.map(\.asTyped)
        // 末尾をまとめて置き換えた後や移動先がない場合は、候補を閉じるだけにする
        if list != nil, !replacedSegments.isEmpty || changing != nil && !isMoving {
            focus = i
            list = nil
            replacedSegments = []
            changing = nil
            return []
        }
        guard isMoving else { return [] }
        focus = i
        list = nil
        replacedSegments = []
        changing = nil
        return showCandidates()
    }

    /// 端で止まり、スペースだけは末尾から先頭に戻る（Apple の日本語入力と同じ）
    mutating func step(_ d: Int, wraps: Bool = false) -> [Effect] {
        if list == nil {
            guard listOfFocus() != nil else {
                let asks = askList(segments[focus].reading, left: leftOfFocus)
                return asks + startWait(.step(d))
            }
            _ = showCandidates()
        }
        guard var l = list else { return [] }
        let i = (l.selected ?? l.first - 1) + d
        if !l.isFull, i >= (l.isSuggestion ? l.rows.count : l.first + l.visibleRows - 2) {
            if l.isSuggestion {
                // 残りの候補が届いていなければ動かず、次のキー入力で広げる
                if replacedSegments.isEmpty, listOfFocus() == nil {
                    return askList(segments[focus].reading, left: leftOfFocus)
                }
                l.rows = expanded(l)
                l.isSuggestion = false
            }
            l.isFull = true
        }
        list = l
        select(i < l.rows.count ? max(0, i) : wraps ? 0 : l.rows.count - 1)
        return []
    }

    /// 残りの候補を追加する（末尾をまとめて置き換える場合は先頭の文節だけの候補）
    func expanded(_ l: Popup) -> [Choice] {
        if replacedSegments.isEmpty {
            let seen = Set(l.rows[l.first...].map(\.text))
            let all = listOfFocus()
            return l.rows + (all?.rows.dropFirst(all!.first).filter { !seen.contains($0.text) } ?? [])
        }
        let first = replacedSegments[0]
        let seen = [first.surface] + l.rows[l.first...].map(\.text)
        let more =
            spelledRows(first)
            ?? {
                let all =
                    lists[Asked(reading: first.reading, left: leftOfFocus)]?.filter { !$0.isFirstClauseOnly } ?? []
                return unique(
                    all + [Choice(first.reading, first.reading), Choice(first.reading.katakana, first.reading)])
            }()
        return l.rows
            + more.filter { !seen.contains($0.text) }.map {
                var c = $0
                c.isFirstClauseOnly = replacedSegments.count > 1
                return c
            }
    }

    mutating func select(_ i: Int) {
        guard var l = list, l.rows.indices.contains(i) else { return }
        l.select(i)
        list = l
        let c = l.rows[i]
        guard !replacedSegments.isEmpty else {
            let isWhole = c.words.reading == segments[focus].reading
            // 予測の候補は、ほかの変換より優先して選んだものではないため選び直しに数えない
            segments[focus].typedReading = isWhole ? nil : segments[focus].reading
            segments[focus].words = c.words
            segments[focus].isChosen = isWhole
            segments[focus].isForgotten = c.scriptName != nil
            segments[focus].isKept = !isWhole
            return
        }
        let rest = segments.suffix(followingCount)
        defer { segments += rest }
        segments.removeSubrange(focus...)
        if c.isFirstClauseOnly {
            var first = replacedSegments[0]
            first.words = c.words
            first.isChosen = true
            first.isForgotten = c.scriptName != nil
            segments += [first] + replacedSegments.dropFirst()
        } else {
            var all = join(replacedSegments)
            all.typedReading = all.words.reading
            all.fixed = c.mark == .corrected ? fixedKeys : nil
            all.words = c.words
            all.isChosen = c.mark == .corrected || c.words.reading == all.typedReading
            all.isForgotten = c.scriptName != nil
            all.isKept = !all.isChosen
            segments.append(all)
        }
    }

    /// クリックした行を選ぶ
    public mutating func choose(_ i: Int) -> [Effect] {
        guard !isConverting, suggestion != nil else {
            select(i)
            return []
        }
        // サジェストウィンドウの行番号には、上に隠れた行が含まれない
        let effects = remembering { $0.takeSuggestion() }
        if let l = list, l.isSuggestion { select(l.first + i) }
        return effects
    }

    mutating func choose(numbered n: Int) -> [Effect] {
        guard let l = list, l.rows.indices.contains(l.top + n - 1) else { return [] }
        select(l.top + n - 1)
        // 選んだ候補を入力したものとして扱い、再び候補を開いたときに読みと表記がずれるのを防ぐ
        list = nil
        replacedSegments = []
        segments = segments.map(\.asTyped)
        return []
    }

    // MARK: 文節の区切りの変更

    mutating func resize(_ d: Int) -> [Effect] {
        let cur = segments[focus]
        var parts = [cur.keys]
        if focus + 1 < segments.count { parts.append(segments[focus + 1].keys) }
        var all = parts[0]
        for p in parts.dropFirst() { all.append(p) }
        let n = cur.reading.count + d
        guard n > 0, n <= all.kana.count else { return [] }
        // 後ろの文節数が変わるため、続きの入力は区切り直した文節の直後に入れる
        if followingCount > 0 { insertsAfterFocus = true }
        let split = all.split([n, all.kana.count - n]).filter { !$0.isEmpty }
        var next = segments
        next.replaceSubrange(
            focus..<(focus + parts.count),
            with: split.map { Segment(keys: $0, words: [Word($0.kana, $0.kana)], isChosen: true, isUnresolved: true) })
        list = nil
        wantsList = false
        replacedSegments = []
        wait = .resize(next)
        let asks = proceed()
        return wait == nil ? asks : asks + startWait(wait!)
    }

    /// 候補が届いていない文節があれば、その依頼を返す
    mutating func resolve(_ s: inout [Segment]) -> [Effect]? {
        for i in s.indices where s[i].isUnresolved {
            let l = context + s[..<i].map(\.surface).joined().withPlainMarks
            guard let c = lists[Asked(reading: s[i].reading, left: l)]?.first else {
                return askList(s[i].reading, left: l)
            }
            s[i].words = c.words
            s[i].isUnresolved = false
        }
        return nil
    }
}
