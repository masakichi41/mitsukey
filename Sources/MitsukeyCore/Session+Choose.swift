extension Session {
    // MARK: 候補の一覧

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
