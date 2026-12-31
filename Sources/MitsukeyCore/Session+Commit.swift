extension Session {
    // MARK: 確定

    func visibleSegments() -> [Segment] {
        if isConverting { return segments }
        var b = buffer
        // 「ほn」は「ほん」とみなせるが、n だけでは判断できないため n のまま残す
        b.flush(keepsN: convertedSegments.isEmpty && segmentsAfterEdit.isEmpty && buffer.kana.isEmpty)
        guard !b.isEmpty else { return convertedSegments }
        if !isEditingKana, kanaFrom == nil, showsMixed, let m = mixedShown, let p = pieces(m) {
            return convertedSegments + p
        }
        if b.isLatin || b.hasStrayLetters || showsMixed || isEditingKana || live == nil {
            let t = b.hasStrayLetters || showsMixed ? runText : b.kana
            return convertedSegments + [
                Segment(
                    keys: b, words: [Word(t, b.kana)],
                    isUnresolved: !isEditingKana && !b.isLatin && b.kana.count > 1 && t == b.kana)
            ]
        }
        // 文節ごとに表示中の表記を割り当て、残りのかなは1つの文節にまとめる
        var counts: [Int] = []
        var clauses: [[Word]] = []
        var at = 0
        var piece: [Word] = []
        for c in ClauseSplitter.split(live!.candidates[0].words) {
            piece += c
            let end = at + piece.reading.count
            guard end <= buffer.kana.count else { break }
            // 表示中の漢字の途中では区切らない
            if shown.contains(where: { $0.start < end && end < $0.end }) { continue }
            counts.append(end - at)
            clauses.append(piece)
            at = end
            piece = []
        }
        let n = b.kana.count
        if at < n { counts.append(n - at) }
        var from = 0
        return convertedSegments
            + zip(b.split(counts), counts.indices).map { keys, i in
                let to = from + counts[i]
                let t =
                    String(text(upTo: min(to, buffer.kana.count)).dropFirst(text(upTo: from).count))
                    + (to > buffer.kana.count ? "ん" : "")
                defer { from = to }
                let isSame = clauses.indices.contains(i) && clauses[i].surface == t
                return Segment(keys: keys, words: isSame ? clauses[i] : [Word(t, keys.kana)], isForgotten: !isSame)
            }
    }

    public mutating func commitVisible() -> [Effect] {
        // 編集中の文節はかなのまま残さず漢字に戻して確定する
        if opened != nil { return commitAll() }
        var effects: [Effect] = []
        // 応答待ちの操作とその間の入力を先に処理する
        while wait != nil { effects += giveUp() }
        splitMerged()
        return isEmpty ? effects : effects + commit(visibleSegments())
    }

    /// 確定に必要な変換が揃っているかを確認し、不足分の依頼を返す（依頼済みのものは除く）
    public mutating func prepareToCommit() -> (isReady: Bool, effects: [Effect]) {
        if case .resize(var s)? = wait { return resolve(&s).map { (false, $0) } ?? (true, []) }
        fold()
        takeHeld()
        // 英字の入力で分けた文節の後半など、未変換の文節も変換してから確定する
        var frozen: [Effect] = []
        if segmentsAfterEdit.contains(where: \.isUnresolved) {
            frozen = freezeRun()
            convertedSegments += segmentsAfterEdit
            segmentsAfterEdit = []
        }
        if !isConverting {
            let asks = frozen + resolveHeads()
            if convertedSegments.contains(where: \.isUnresolved) { return (false, asks) }
        }
        if !isConverting, !isEditingKana, kanaFrom == nil, !isMixedCurrent,
            english == .keys || buffer.hasStrayLetters && mixedShown != nil
        {
            return answeredKeys == buffer.typed ? (true, []) : (false, askKeys())
        }
        guard let r = finalReading, conversion(r) == nil else { return (true, []) }
        return (false, ask(r))
    }

    /// 応答がなかった依頼をやり直せるようにする（変換エンジンの異常終了など）
    public mutating func unanswered(_ e: Effect) {
        switch e {
        case .convert(let reading, let left, _, _): asked.remove(Asked(reading: reading, left: left))
        case .list(let reading, let left): askedLists.remove(Asked(reading: reading, left: left))
        case .convertKeys(let keys, _, _): if askedKeys == keys { askedKeys = "" }
        default: break
        }
        for i in rehearsal.indices { rehearsal[i].unanswered(e) }
    }

    var finalReading: String? {
        guard !isConverting, !isEditingKana, kanaFrom == nil, !buffer.isLatin, !convertsRomaji, !isMixedCurrent,
            !buffer.hasHalfConsonant
        else { return nil }
        let r = buffer.kanaWithFinalN
        return r.count > 1 ? r : nil
    }

    /// 入力が止まり、最後までの変換結果を表示している
    var isAtRest: Bool {
        isPaused && !isConverting && !isEditingKana && kanaFrom == nil && !convertsRomaji && !isMixedCurrent
            && buffer.pending.isEmpty
            && live?.reading == buffer.kana
    }

    /// 入力ソースの切り替え時などに最後まで変換して確定する（停止後の表示は変えない）
    public mutating func commitAll() -> [Effect] {
        var effects: [Effect] = []
        while wait != nil { effects += giveUp() }
        splitMerged()
        fold()
        takeHeld()
        return isEmpty ? effects : effects + commit(finished())
    }

    /// 最後まで変換した文節（segmentsAfterEdit は含まない）
    mutating func finished() -> [Segment] {
        if isAtRest { return visibleSegments() }
        if let r = finalReading, let c = conversion(r) {
            buffer.flush()
            return convertedSegments + pieces(c, of: buffer)
        }
        if !isConverting, isMixedCurrent || english == .keys || buffer.hasStrayLetters && mixedShown != nil,
            let p = mixedPieces
        {
            return convertedSegments + p
        }
        return visibleSegments()
    }

    mutating func commit(_ s: [Segment]) -> [Effect] {
        let s = s + segmentsAfterEdit
        let t = s.surface
        committed += s
        typed.append(t.withPlainMarks)
        last = s.map(\.asTyped)
        return [.insert(options.punctuation.shown(t))] + clear(keepsLast: true)
    }

    mutating func clear(keepsLast: Bool = false) -> [Effect] {
        typed.trim()
        let words = committed.flatMap { s in
            s.words.map {
                Learned(
                    $0.surface.withPlainMarks, $0.reading, isChosen: s.isChosen,
                    isConverted: !s.isUnresolved && !s.isForgotten
                        && ($0.isSpelled || !$0.reading.contains(where: \.isLatinLetter)))
            }
        }
        if !keepsLast, !committed.isEmpty { last = [] }
        convertedSegments = []
        segmentsAfterEdit = []
        editStart = 0
        stateBeforeEdit = nil
        pendingSelection = nil
        committed = []
        startRun()
        // 次の文で同じローマ字を入力したときに、かなに戻した語として扱わない
        kanaKeys = ""
        isConverting = false
        insertsAfterFocus = false
        segments = []
        focus = 0
        list = nil
        wantsList = false
        wantsChange = false
        replacedSegments = []
        changing = nil
        stateBeforeConversion = nil
        segmentsBeforeMerge = []
        conversions = [:]
        lists = [:]
        asked = []
        askedLists = []
        wait = nil
        token += 1
        waitToken += 1
        original = nil
        originalMarks = []
        return words.isEmpty ? [] : [.learn(words)]
    }

    // MARK: 再変換

    /// 直前に確定した文の再変換（かなキー2回、⌃⇧R、⌃delete）
    public mutating func reconvertLast(left: String? = nil) -> [Effect] {
        guard isEmpty, !last.isEmpty else { return [] }
        let t = last.surface
        if let left {
            typed = TypedText(options.punctuation.read(left))
        } else if context.hasSuffix(t.withPlainMarks) {
            typed = TypedText(String(context.dropLast(t.count)))
        }
        begin(last, focus: 0)
        last = []
        original = t
        stateBeforeConversion = nil
        return [.takeBack(options.punctuation.shown(t))] + showCandidates()
    }

    /// クライアントで選択した文字列の再変換
    public mutating func reconvert(_ words: [Word], left: String) -> [Effect] {
        let words = words.map(options.punctuation.read)
        // 読みが空の語は文節にならないため、文節が1つも無いことがある
        let clauses = ClauseSplitter.split(words)
        guard isEmpty, !clauses.isEmpty else { return [] }
        typed = TypedText(options.punctuation.read(left))
        last = []
        begin(clauses.map { Segment(keys: RomajiBuffer(spelling: $0.reading), words: $0) }, focus: 0)
        original = words.surface
        stateBeforeConversion = nil
        originalMarks = words.surface.filter(Punctuation.isMark)
        return showCandidates()
    }

    // MARK: 応答待ち

    mutating func startWait(_ w: Wait) -> [Effect] {
        wait = w
        waitToken += 1
        return [.timer(.wait, token: waitToken)]
    }

    var isConverted: Bool {
        convertsRomaji ? answeredKeys == buffer.typed || mixedPieces != nil : conversion(buffer.kana) != nil
    }

    /// 必要な結果が届いていれば、応答待ちの操作を再開する
    mutating func proceed() -> [Effect] {
        guard let w = wait else { return [] }
        var effects: [Effect]
        switch w {
        case .enter(let last):
            guard isConverted else { return [] }
            wait = nil
            effects = enter(last: last)
        case .finish:
            guard isConverted else { return [] }
            wait = nil
            effects = finishEditing()
        case .whole:
            guard isConverted else { return [] }
            wait = nil
            effects = gatherShown()
        case .step(let d):
            guard listOfFocus() != nil else { return [] }
            wait = nil
            effects = step(d)
        case .resize(var s):
            if let asks = resolve(&s) {
                wait = .resize(s)
                return asks
            }
            wait = nil
            segments = s
            effects = []
        }
        return effects + release()
    }

    /// 待ち時間の上限を過ぎたら表示どおりに進める
    mutating func giveUp() -> [Effect] {
        let w = wait
        wait = nil
        switch w {
        case .enter(let last):
            let s = visibleSegments()
            begin(s, focus: entry(s.count, last: last), atEnd: last)
            _ = arrive()
        case .resize(let s): segments = s
        case .finish: return finishEditing() + release()
        case .whole: return gatherShown() + release()
        case .step, nil: break
        }
        return release()
    }

    mutating func release() -> [Effect] {
        // 続けて次の応答待ちに入った場合は、その上限のタイマーを残す
        if wait == nil { waitToken += 1 }
        let keys = queued
        queued = []
        var effects: [Effect] = []
        for (i, k) in keys.enumerated() {
            effects += handle(k).effects
            if wait != nil {
                queued += keys[(i + 1)...]
                break
            }
        }
        return effects
    }
}
