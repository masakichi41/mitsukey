extension Session {
    // MARK: 文節の編集

    /// 選択中の文節の編集を始める（at は文の先頭からの読みの文字数）
    mutating func unfold(at: Int) -> [Effect] {
        let from = segments[..<focus].reduce(0) { $0 + $1.reading.count }
        let all = segments
        let i = focus
        let before = stateBeforeEdit ?? stateBeforeConversion
        resume()
        convertedSegments = Array(all[..<i])
        segmentsAfterEdit = Array(all[(i + 1)...])
        stateBeforeEdit = before
        unfold(all[i], at: at - from)
        return []
    }

    /// at は文節の先頭からの読みの文字数
    mutating func unfold(_ s: Segment, at: Int) {
        startRun()
        buffer = KeyWord.words(of: s).map(RomajiBuffer.init(showing:)) ?? s.keys
        buffer.fullWidthDigits = options.fullWidthDigits
        opened = s
        isEditingKana = true
        isPaused = false
        token += 1
        editStart = convertedSegments.count
        // 英単語はつづりで表示して読みと文字数が違うため、先頭付近以外は末尾から数える
        let n = buffer.kana.count
        let i = at <= 1 && at != s.reading.count - 1 || at > s.reading.count ? at : n - s.reading.count + at
        buffer.moveCursorToStart()
        buffer.moveCursor(by: max(0, min(i, n)))
    }

    /// 英単語の末尾で分けると読みの文字数が変わる（tsu の「つ」→ t と「す」）
    var runLength: Int {
        (convertsRomaji || isMixedCurrent ? mixedPieces : nil).map { $0.reduce(0) { $0 + $1.reading.count } }
            ?? pausedReading.count
    }

    /// ⌥←→でカーソルの隣の文節の編集を始める（文末ではどちらも最後の文節）
    mutating func openNear(_ isLeft: Bool) -> [Effect] {
        let at = convertedSegments.reduce(0) { $0 + $1.reading.count } + runLength
        if isLeft, at == 0 { return [] }
        pendingSelection = isLeft ? (at - 1, at - 1) : segmentsAfterEdit.isEmpty ? (at - 1, -1) : (at, at + 1)
        insertsAfterFocus = true
        return enter(last: false)
    }

    /// 変換が届いた後、pendingSelection の指定があれば文節の編集を始める
    mutating func arrive() -> [Effect]? {
        let cursor = pendingSelection?.cursor
        pendingSelection = nil
        guard let cursor else { return nil }
        return unfold(at: cursor < 0 ? segments[..<focus].reduce(1) { $0 + $1.reading.count } : cursor)
    }

    public var isOpenChanged: Bool {
        guard let old = opened else { return false }
        return !buffer.pending.isEmpty
            || buffer.kana != (KeyWord.words(of: old).map { RomajiBuffer(showing: $0).kana } ?? old.reading)
    }

    /// 編集を終えた場合の表示を複製の上で求める（確定結果と一致させるため同じ手順を使う）
    mutating func rehearse(_ operate: (inout Session) -> [Effect]) -> [Effect] {
        guard var s = rehearsal.first else { return [] }
        rehearsal = []
        let asks = operate(&s).filter {
            switch $0 {
            case .convert, .convertKeys: true
            default: false
            }
        }
        let (isReady, more) = s.prepareToCommit()
        guard isReady else {
            rehearsal = [s]
            return asks + more
        }
        let all = s.finished() + s.segmentsAfterEdit
        // 英字が混ざってかなのまま残った箇所も、変換してから表示する
        if all.contains(where: \.isUnresolved) {
            s.accept(all)
            rehearsal = [s]
            return asks + more + rehearse { _ in [] }
        }
        let rest = segmentsAfterEdit.reduce(0) { $0 + $1.reading.count }
        // 前後の読みは変わらないため、その長さから編集した文節の範囲を求める
        let from = convertedSegments.reduce(0) { $0 + $1.reading.count }
        let to = all.reduce(0) { $0 + $1.reading.count } - rest
        var at = 0
        let edited = all.indices.filter { i in
            defer { at += all[i].reading.count }
            return at < to && at + all[i].reading.count > from
        }
        // かなのまま変わらない場合はカーソルを残す
        guard let a = edited.first, let b = edited.last, all.map(\.surface).joined() != composed.text else { return [] }
        editedPreview = (all, a..<(b + 1))
        return []
    }

    mutating func accept(_ s: [Segment]) {
        startRun()
        convertedSegments = s
        segmentsAfterEdit = []
        editStart = 0
    }

    /// 文節の編集を終える（変更がなければ元に戻し、あれば前後とつないで変換し直す）
    mutating func fold() {
        if let editedPreview { return accept(editedPreview.segments) }
        guard let old = opened else { return }
        let isSame = !isOpenChanged
        var keys = buffer
        keys.moveCursorToEnd()
        if isSame || keys.isLatin {
            startRun()
            convertedSegments.append(
                keys.kana == old.surface || !keys.isLatin
                    ? old : Segment(keys: keys, words: [Word(keys.kana, keys.kana)]))
            return
        }
        let isEnglish = old.words.contains(where: \.isSpelled)
        if isEnglish {
            keys = RomajiBuffer(typing: keys.typed, fullWidthDigits: options.fullWidthDigits)
            keys.flush()
        }
        startRun()
        rejoin(Segment(keys: keys, words: [Word(keys.kana, keys.kana)]))
        if isEnglish { english = .keys }
    }

    /// 編集した箇所を未確定文字列に戻して変換し直す
    /// 入力ミスの前後は区切りもずれているため（友達|お公園に）、隣の文節もつなぐ
    mutating func rejoin(_ s: Segment) {
        func near(_ x: Segment?) -> Segment? {
            x.flatMap {
                $0.isDecided || s.keys.hasStrayLetters || $0.keys.hasStrayLetters || $0.words.reading != $0.reading
                    ? nil : $0
            }
        }
        let before = near(convertedSegments.last)
        let next = near(segmentsAfterEdit.first)
        if before != nil { convertedSegments.removeLast() }
        if next != nil { segmentsAfterEdit.removeFirst() }
        editStart = convertedSegments.count
        isPaused = false
        let all = [before, s, next].compactMap(\.self)
        buffer = join(all).keys
        buffer.fullWidthDigits = options.fullWidthDigits
        if hasEnglishWord, !buffer.hasStrayLetters { english = .keys }
        // 変換が届くまで前後の文節の漢字を表示しておく
        let seen = Candidate(words: all.flatMap(\.words), score: 0)
        live = Conversion(reading: buffer.kana, candidates: [seen], stats: nil)
        shown = judge.keep(seen)
    }

    /// 編集を始めずに削除や入力をした箇所も、前後とつないで変換し直す
    mutating func rejoinEdit() -> Bool {
        guard isEditing, opened == nil, !buffer.isLatin, buffer.pending.isEmpty || buffer.pending == "n" else {
            return false
        }
        let all = visibleSegments()[editStart...]
        guard !all.isEmpty,
            all.allSatisfy({
                ($0.isUnresolved || !$0.isDecided) && !$0.keys.hasStrayLetters && $0.words.reading == $0.reading
            })
        else { return false }
        convertedSegments.removeSubrange(editStart...)
        startRun()
        rejoin(join(Array(all)))
        return true
    }

    /// ←→で文節を選ぶ（文の途中では編集箇所の前か後ろ）
    mutating func walk(_ d: Int) -> [Effect] {
        let from = convertedSegments[..<editStart].reduce(0) { $0 + $1.reading.count }
        let to = convertedSegments.reduce(0) { $0 + $1.reading.count } + runLength
        if rejoinEdit() { pendingSelection = (d < 0 ? max(0, from - 1) : to, nil) }
        insertsAfterFocus = options.editsInPlace
        return enter(last: d < 0)
    }

    /// 編集を終えたときに必要な変換を先に依頼する
    mutating func askFolded() -> [Effect] {
        guard buffer.pending.isEmpty else { return [] }
        var s = self
        s.fold()
        let effects = s.buffer.isEmpty || s.convertsRomaji ? [] : s.ask(s.buffer.kana, isAhead: true)
        asked = s.asked
        return effects
    }

    /// 編集を終えて char 文字目を含む文節を選ぶ（cursor があれば続けて編集を始める）
    mutating func leave(to char: Int, cursor: Int? = nil) -> [Effect] {
        fold()
        pendingSelection = (char, cursor)
        insertsAfterFocus = true
        return enter(last: false)
    }

    /// nil の場合は通常のキー処理に進む
    mutating func handleOpened(_ key: Key) -> [Effect]? {
        let from = convertedSegments.reduce(0) { $0 + $1.reading.count }
        rehearsal = []
        switch key {
        // 表示中の変換結果から操作を続ける
        case .enter, .space, .down, .tab, .shiftSpace, .pageUp, .pageDown, .shiftTab, .whole: break
        default: editedPreview = nil
        }
        switch key {
        case .left, .shiftLeft, .optionLeft:
            buffer.flush()
            if buffer.cursor > 0 {
                buffer.moveCursor(by: -1)
                return []
            }
            return from == 0 ? [] : leave(to: from - 1, cursor: key == .optionLeft ? from - 1 : nil)
        case .right, .shiftRight, .optionRight:
            buffer.flush()
            if !buffer.isCursorAtEnd {
                buffer.moveCursor(by: 1)
                return []
            }
            if segmentsAfterEdit.allSatisfy(\.keys.isHalfTyped) { return returnToEnd() }
            // 英単語は編集中と編集後で読みの長さが違うため、末尾から数える
            let rest = segmentsAfterEdit.reduce(0) { $0 + $1.reading.count }
            fold()
            let to = (convertedSegments + segmentsAfterEdit).reduce(buffer.kana.count) { $0 + $1.reading.count } - rest
            pendingSelection = (to, key == .optionRight ? to + 1 : nil)
            insertsAfterFocus = true
            return enter(last: false)
        case .space where !buffer.isLatin, .down, .tab, .shiftSpace, .pageUp, .pageDown, .shiftTab:
            buffer.flush()
            return leave(to: from + (opened!.words.contains(where: \.isSpelled) ? 0 : max(0, buffer.cursor - 1)))
        case .char(let c):
            if buffer.isCursorAtEnd {
                // 末尾での入力は通常の入力として扱う（ユーザーが決めた文節は変えない）
                if opened!.isDecided, buffer.kana == opened!.surface || buffer.kana == opened!.reading {
                    let s = opened!
                    startRun()
                    convertedSegments.append(s)
                    editStart = convertedSegments.count
                } else {
                    let keys =
                        opened!.words.contains(where: \.isSpelled)
                        ? RomajiBuffer(typing: buffer.typed, fullWidthDigits: options.fullWidthDigits) : buffer
                    startRun()
                    buffer = keys
                }
                return type(c)
            }
            if buffer.pending.isEmpty { buffer.separate() }
            if c.isUppercase, !buffer.isLatin, !buffer.isAtLetter {
                // 途中に英字を入力した場合はカーソル位置で文節を分ける
                buffer.flush()
                let n = buffer.cursor
                let parts = buffer.split([n, buffer.kana.count - n])
                let old = opened!
                let isEnglish = old.words.contains(where: \.isSpelled)
                func piece(_ k: RomajiBuffer) -> [Segment] {
                    k.isEmpty
                        ? []
                        : k.kana == old.reading
                            ? [old]
                            : [
                                Segment(
                                    keys: k, words: [Word(k.kana, k.kana)], isUnresolved: !isEnglish && k.kana.count > 1
                                )
                            ]
                }
                let (a, b) = (piece(parts[0]), piece(parts[1]))
                startRun()
                convertedSegments += a
                segmentsAfterEdit = b + segmentsAfterEdit
                editStart = convertedSegments.count
                return type(c)
            }
            if buffer.isAtLetter, !buffer.isLatin, buffer.pending.isEmpty, c.isLetter {
                buffer.insertLiteral(String(c), typed: c)
            } else {
                buffer.insert(c)
            }
            return askFolded()
        case .option, .keypad, .optionSpace:
            switch key {
            case .option(let c, let shift): if let s = RomajiTable.option(c, shift: shift) { _ = literal(s, c) }
            case .keypad(let c): _ = literal(String(c), c)
            default: _ = literal("\u{3000}", " ")
            }
            return askFolded()
        case .backspace:
            token += 1
            if buffer.pending.isEmpty, buffer.cursor == 0 {
                // 前の文節の末尾を消す（編集中の文節に変更があれば、つないで編集を続ける）
                guard let last = convertedSegments.popLast() else { return [] }
                if buffer.kana == opened!.reading {
                    segmentsAfterEdit.insert(opened!, at: 0)
                    unfold(last, at: .max)
                } else {
                    let now = buffer
                    unfold(join([last, opened!]), at: 0)
                    buffer = KeyWord.words(of: last).map(RomajiBuffer.init(showing:)) ?? last.keys
                    let n = buffer.kana.count
                    buffer.append(now)
                    buffer.moveCursorToStart()
                    buffer.moveCursor(by: n)
                }
            }
            buffer.deleteBackward()
            if buffer.isEmpty { return deletedClause() }
            return askFolded()
        case .optionBackspace: return deletedClause()
        case .script, .shiftTap:
            buffer.moveCursorToEnd()
            return nil
        default: return nil
        }
    }

    /// 編集を終えて文末に戻る
    /// 最後の2文節は入力途中の場合があるため（こうえ|んに）、続きの入力で変換し直せるようにする
    mutating func returnToEnd() -> [Effect] {
        fold()
        _ = !isConverting && rejoinEdit()
        // 変換が届く前に進むと、前後の文節の漢字が一時的にかなに戻る
        if !isConverting, !buffer.kana.isEmpty, !buffer.isLatin, !isConverted {
            return (convertsRomaji ? askKeys() : ask(buffer.kana)) + startWait(.finish)
        }
        return finishEditing()
    }

    mutating func finishEditing() -> [Effect] {
        var effects: [Effect] = []
        let pending = (stateBeforeEdit ?? stateBeforeConversion)?.buffer.pending ?? ""
        if isConverting {
            insertsAfterFocus = false
            followingCount = 0
            resume()
        } else if isAtRest {
            convertedSegments = visibleSegments()
        } else {
            effects = freezeRun()
        }
        convertedSegments += segmentsAfterEdit
        segmentsAfterEdit = []
        editStart = 0
        stateBeforeEdit = nil
        stateBeforeConversion = nil
        startRun()
        token += 1
        effects += resolveHeads()
        let half =
            !pending.isEmpty && convertedSegments.last?.keys.isHalfTyped == true ? [convertedSegments.removeLast()] : []
        let tail =
            convertedSegments.suffix(2).reversed().prefix {
                !$0.isDecided && !$0.keys.hasStrayLetters && $0.words.reading == $0.reading
            }.reversed() + half
        guard !tail.isEmpty else { return effects }
        convertedSegments.removeLast(tail.count - half.count)
        buffer = join(tail).keys
        buffer.fullWidthDigits = options.fullWidthDigits
        buffer.unflush(pending)
        let seen = Candidate(words: tail.flatMap(\.words), score: 0).prefix(buffer.kana.count)
        if !seen.words.isEmpty {
            live = Conversion(reading: seen.reading, candidates: [seen], stats: nil)
            shown = judge.keep(seen)
        }
        // 続きを入力するまで表示を変えないよう、別の読み方（げんい → げんに）は渡さない
        isPaused = true
        isAfterDelete = true
        guard buffer.pending.isEmpty else { return effects + convertKana() }
        let reading = buffer.kana
        return effects
            + (conversion(reading) == nil && asked.insert(Asked(reading: reading, left: left)).inserted
                ? [.convert(reading: reading, left: left, isAhead: false)] : [])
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

    // MARK: かなへの復元、削除、文字種の変換

    var lastClauseStart: Int {
        guard let l = live, let top = l.candidates.first else { return 0 }
        var at = 0
        var start = 0
        let end = min(buffer.kana.count, l.reading.count)
        for c in ClauseSplitter.split(top.words) where at < end {
            start = at
            at += c.reading.count
        }
        return start
    }

    /// 最後の文節だけをかなに戻す（1回目の esc）
    mutating func revertTail() -> [Effect] {
        buffer.flush()
        if buffer.isEmpty {
            guard let l = convertedSegments.popLast() else { return clear() }
            startRun()
            buffer = l.keys
        } else {
            if convertsRomaji, kanaFrom == nil { isolateLastPiece() }
            let p = kanaFrom ?? lastClauseStart
            if p > 0, let c = live {
                let n = buffer.kana.count
                let both = buffer.split([p, n - p])
                let before = pieces(
                    Conversion(
                        reading: String(c.reading.prefix(p)), candidates: [c.candidates[0].prefix(p)], stats: nil),
                    of: both[0])
                convertedSegments += before
                startRun()
                buffer = both[1]
            } else {
                let b = buffer
                startRun()
                buffer = b
            }
        }
        isEditingKana = true
        token += 1
        return []
    }

    mutating func restore(_ t: Snapshot) -> [Effect] {
        isConverting = false
        segments = []
        list = nil
        wantsList = false
        replacedSegments = []
        trailing = nil
        changing = nil
        stateBeforeConversion = nil
        insertsAfterFocus = false
        segmentsBeforeMerge = []
        startRun()
        segmentsAfterEdit = t.segmentsAfterEdit
        editStart = t.editStart
        opened = t.opened
        editedPreview = t.editedPreview
        pendingSelection = nil
        if !isEditing { stateBeforeEdit = nil }
        convertedSegments = t.convertedSegments
        buffer = t.buffer
        isEditingKana = t.isEditingKana
        kanaFrom = t.kanaFrom
        live = t.live
        shown = t.shown
        judge = t.judge
        mixed = t.mixed
        mixedShown = t.mixedShown
        english = t.english
        // 同じ結果がもう一度届くと先頭の文節が確定するため、依頼し直さない
        if t.answeredKeys == buffer.typed {
            askedKeys = t.askedKeys
            answeredKeys = t.answeredKeys
        }
        // 候補は出し直さず、停止中だった場合は表示どおりに確定する
        isAfterDelete = true
        isPaused = t.isPaused
        token += 1
        if isEditingKana || buffer.isLatin { return [] }
        return (convertsRomaji ? askKeys() : convertKana()) + [.timer(.lull, token: token)]
    }

    mutating func revertAll(_ s: [Segment]) -> [Effect] {
        let keys = join(s).keys
        isConverting = false
        segments = []
        list = nil
        wantsList = false
        replacedSegments = []
        insertsAfterFocus = false
        segmentsBeforeMerge = []
        convertedSegments = []
        segmentsAfterEdit = []
        editStart = 0
        stateBeforeEdit = nil
        startRun()
        buffer = keys
        isEditingKana = true
        token += 1
        return []
    }

    mutating func isolateLastPiece() {
        guard let p = mixedPieces, p.count > 1 else { return }
        convertedSegments += p.dropLast()
        startRun()
        buffer = p.last!.keys
    }

    /// ローマ字を入力し直す（「ん」の読み方は sonna →「そんな」のように前の読みに合わせる）
    private mutating func retype(_ keys: String) {
        let old = buffer.kana
        buffer = RomajiBuffer(typing: keys, fullWidthDigits: options.fullWidthDigits)
        for n in (1...max(1, old.count)).reversed() {
            if let b = buffer.reread(as: String(old.prefix(n))) {
                buffer = b
                break
            }
        }
    }

    /// 英単語 front の後ろから1文字消す
    /// 英単語の末尾は次の文字とつながって読まれるため（viewwo、versionno）、後ろだけを読み直す
    private mutating func deleteBackward(after front: String) -> RomajiBuffer {
        var own = RomajiBuffer(typing: buffer.typed.dropFirst(front.count), fullWidthDigits: options.fullWidthDigits)
        own.deleteBackward()
        shorten(to: front + own.typed)
        return own
    }

    private mutating func shorten(to keys: String) {
        // 子音を消すと、つながっていた「っ」や「ん」が残るため入力し直す（committ）
        let old = buffer
        let isPending = !buffer.pending.isEmpty
        buffer.deleteBackward()
        if isPending || buffer.typed != keys {
            buffer = old
            retype(keys)
        }
    }

    /// 英語まじりの表示から1文字消す（英単語以外は最後の文節をかなに戻してから消す）
    /// 入力し直したときに元の変換に戻るよう、前の文節は切り離さない（Hydra|ちお → hydration）
    mutating func deleteFromEnglish() {
        guard var words = mixed?.words, let l = words.popLast(), var piece = mixedPieces?.last?.keys else { return }
        var front: String { words.map(\.keys).joined() }
        if l.isSpelled {
            // GitHub → GitHu
            let keys = String(l.keys.dropLast())
            retype(front + keys)
            if !keys.isEmpty {
                words.append(KeyWord(l.surface.count == l.keys.count ? String(l.surface.dropLast()) : keys, keys: keys))
            }
        } else if let last = isKanaTail ? [l] : KeyWord.clauses(words + [l]).last, !last.contains(where: \.isSpelled) {
            // 区切りが語の途中にあると日本語が1つにまとまるため、最後の文節にかかる語だけを戻す
            let tail = ClauseSplitter.split(last.map { Word($0.surface, $0.kana) }).last?.reading.count ?? 0
            var n = 0
            let count = last.reversed().prefix { w in
                defer { n += w.kana.count }
                return n < tail
            }.count
            let size = last.suffix(count).reduce(0) { $0 + $1.keys.count }
            if count > 0, count < last.count, let parts = piece.split(typed: [piece.typed.count - size, size]) {
                piece = parts[1]
                words.removeLast(count - 1)
            } else {
                words.removeLast(last.count - 1)
            }
            piece.deleteBackward()
            // 「ちょっ|と」の「と」を消すと tyot が「ちょt」に戻るため、「っ」を単独の入力に直す
            if piece.isEmpty, let w = words.last, !w.isLatin {
                let end = RomajiBuffer(typing: w.keys, fullWidthDigits: options.fullWidthDigits).pending
                if end == "n" {
                    words[words.count - 1].keys += "n"
                } else if end.count == 1, w.surface.hasSuffix("っ") {
                    words[words.count - 1].keys = w.keys.dropLast() + "ltu"
                }
            }
            shorten(to: front + piece.typed)
            if !piece.isEmpty {
                words.append(KeyWord(piece.kana, keys: piece.typed))
                kanaKeys = buffer.typed
            }
        } else if words.last?.isSpelled == true {
            let own = deleteBackward(after: front)
            if !own.isEmpty { words.append(KeyWord(own.kana + own.pending, keys: own.typed)) }
        } else {
            buffer.deleteBackward()
            // 「買っ|た」や「本|の」の後ろを消すと前の語のローマ字も変わるため、その語もかなに戻す
            while let w = words.last, !w.isSpelled,
                !buffer.typed.hasPrefix(front) || buffer.typed.dropFirst(front.count) == "n"
            { words.removeLast() }
            let rest = KeyWord("", keys: String(buffer.typed.dropFirst(front.count)))
            if !rest.keys.isEmpty { words.append(KeyWord(rest.kana, keys: rest.keys)) }
        }
        if words.isEmpty { dropMixed() } else { showMixed(words) }
        if !buffer.hasStrayLetters, !hasEnglishWord { english = .none }
    }

    mutating func deleteBackward() -> [Effect] {
        suggestion = nil
        wantsSuggestion = false
        token += 1
        isPaused = false
        isAfterDelete = true
        if !isEditingKana, buffer.isEmpty {
            // 変換済みの最後の文節に戻る（英単語を含まなければかなに戻す）
            guard let l = convertedSegments.popLast() else { return segmentsAfterEdit.isEmpty ? clear() : [] }
            editStart = min(editStart, convertedSegments.count)
            startRun()
            buffer = l.keys
            if !buffer.isLatin { if let words = KeyWord.words(of: l) { showMixed(words) } else { kanaFrom = 0 } }
        }
        var effects: [Effect] = []
        if isEditingKana || buffer.isLatin {
            buffer.deleteBackward()
        } else if kanaFrom == nil, showsMixed, let m = mixedShown, buffer.typed != m.keys {
            _ = deleteBackward(after: m.keys)
            if buffer.typed == m.keys { showMixed(m.words) } else { effects = askKeys() }
        } else if kanaFrom == nil, showsMixed, let m = mixedShown {
            mixed = m
            deleteFromEnglish()
        } else if !buffer.pending.isEmpty {
            // 「っ」が残ると続きの英字とつながらないため（app → あっ）、ローマ字を1つ消す
            if convertsRomaji {
                retype(String(buffer.typed.dropLast()))
                effects = askKeys()
            } else {
                buffer.deleteBackward()
            }
        } else {
            // 英字が残っている場合は、変換済みの部分より後ろだけをかなに戻す（昨日は|chろ）
            let end = live?.reading.count ?? 0
            let p = min(kanaFrom ?? .max, buffer.hasStrayLetters && end < buffer.kana.count ? end : lastClauseStart)
            dropMixed()
            buffer.deleteBackward()
            let n = buffer.kana.count
            judge.truncate(to: n)
            if let l = live, l.reading.count > n {
                live = Conversion(reading: String(l.reading.prefix(n)), candidates: l.candidates, stats: nil)
            }
            // 消した箇所の漢字は、同じ長さまで入力し直しても復元しない
            shown = shown.filter { $0.end <= n }
            kanaFrom = p < n ? p : nil
        }
        if buffer.isEmpty {
            let latin = buffer.isLatin
            startRun()
            if latin, isEmpty { return clear() }
        }
        // 余分な文字による誤判定（issuer → いっすえr、designia → でSign）を確認し直す
        if !isEditingKana, !buffer.isLatin, isMixedCurrent || !convertsRomaji && hasEnglishWord {
            askedKeys = ""
            recheckedKeys = buffer.typed
            effects += askKeys()
        }
        return isEmpty ? clear() : effects + [.timer(.lull, token: token)]
    }

    mutating func deleteClause() -> [Effect] {
        if isEditingKana || !buffer.pending.isEmpty { return deleteBackward() }
        if !buffer.isEmpty {
            let all = visibleSegments()
            convertedSegments = Array(all.dropLast()) + all.last!.splittingPunctuation
        }
        _ = convertedSegments.popLast()
        return deletedClause()
    }

    mutating func deletedClause() -> [Effect] {
        editStart = min(editStart, convertedSegments.count)
        // 英単語の末尾は「っ」や「ん」と読まれていてもつづりを残す
        if convertedSegments.last?.words.last?.isSpelled == false {
            convertedSegments[convertedSegments.count - 1].keys.separate()
        }
        startRun()
        token += 1
        return isEmpty ? clear() : segmentsAfterEdit.isEmpty ? returnToEnd() : []
    }

    mutating func transliterate(_ s: Script) -> [Effect] {
        buffer.flush()
        let all = convertedSegments[editStart...] + (buffer.isEmpty ? [] : [Segment(keys: buffer, words: [])])
        guard !all.isEmpty else { return [] }
        startRun()
        token += 1
        convertedSegments[editStart...] = [transliterated(Array(all), s)]
        return []
    }

    func transliterated(_ s: [Segment], _ script: Script) -> Segment {
        var one = join(s)
        let reading = one.reading.hiragana
        one.words = [
            Word(script.text(reading: reading, typed: one.keys.keystrokes(in: 0..<one.reading.count)), one.reading)
        ]
        one.isForgotten = true
        one.isKept = true
        return one
    }
}
