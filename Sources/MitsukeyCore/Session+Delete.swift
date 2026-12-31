extension Session {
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
