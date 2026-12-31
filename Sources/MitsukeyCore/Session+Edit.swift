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
}
