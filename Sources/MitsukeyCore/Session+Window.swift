/// サジェストウィンドウ（置き換えの候補、続きの予測、入力ミスの訂正）
extension Session {
    // MARK: 候補の収集

    public mutating func fired(_ timer: Timer, token: Int) -> [Effect] {
        switch timer {
        case .lull:
            guard token == self.token else { return [] }
            // 文の途中では続きがすでにあるため予測しない
            wantsPrediction = options.predicts && !isAfterDelete && segmentsAfterEdit.isEmpty
            // 読みモデルを順番に使うため、訂正を先に依頼する（入力ミスの場合は予測が役に立たない）
            return askFix() + askPrediction() + [.timer(.pause, token: token)]
        case .pause where isOpen:
            // 子音の入力途中はカーソルを残す
            guard token == self.token, isOpenChanged, editedPreview == nil, wait == nil,
                buffer.pending.isEmpty || buffer.pending == "n"
            else { return [] }
            var s = self
            s.isRehearsing = true
            rehearsal = [s]
            return rehearse { _ in [] }
        case .pause:
            guard token == self.token, !isConverting, !isEditingKana, kanaFrom == nil, !buffer.isLatin, !isPaused else {
                return []
            }
            isPaused = true
            takeHeld()
            let fix = askFix()
            if convertsRomaji || isMixedCurrent {
                if let m = mixed, m.keys == buffer.typed, buffer.pending.isEmpty { mixedShown = m }
                suggestKeys()
                return (takeEarlyFix() ?? []) + fix
            }
            // 文節を削除した直後は削除前の変換が残っているため、現在の読みで選び直す
            if let l = live, l.candidates.first?.reading != l.reading {
                live = nil
                guard let c = conversion(buffer.kana) else { return ask(buffer.kana) }
                return apply(c)
            }
            // 削除の直後は編集中とみなして表示を変えない（Apple の日本語入力と同じ）
            if !isAfterDelete { relax() }
            wantsSuggestion = !isAfterDelete
            return suggest() + fix
        case .wait:
            guard token == waitToken, wait != nil else { return [] }
            miss()
            return giveUp()
        }
    }

    /// 訂正、Place の候補、続きの予測の順に集める（1つのウィンドウには同じ箇所の候補だけを出す）
    /// 続きの入力を待たせないよう、変換の依頼は1件ずつ行う
    mutating func suggest() -> [Effect] {
        guard wantsSuggestion, !isConverting else { return [] }
        let kana = pausedReading
        guard let c = conversion(kana) else { return ask(kana, isAhead: buffer.pending == "n") }
        if let effects = takeEarlyFix() { return effects }
        guard shownFix == nil else { return suggestTail(c) }
        let (from, whole) = scope(kana)
        // 入力ミスの訂正の依頼を妨げないよう、先行変換として依頼する
        guard let all = conversions[whole] else { return askWhole(whole, isAhead: true) }
        guard let p = place(in: all, seen()[from...], from), p.isShown else { return suggestTail(c) }
        var rows = p.ideas
        if p.isDoubt {
            let left = context + p.before.withPlainMarks
            guard let all = lists[Asked(reading: p.reading, left: left)] else { return askList(p.reading, left: left) }
            // 数字の全角と半角だけが違う候補は、1文節の場合だけ出す
            rows = p.rows(all).filter { c in
                !c.isUnlikely && (p.clauses.count == 1 || Choice(c.words.map(\.withOtherDigits)).text != p.text)
            }
        }
        // 予測は末尾の1〜2文節が対象のため、置き換える箇所と一致する場合だけ混ぜる
        let start = convertedSegments[from...].reduce(0) { $0 + $1.reading.count } + tailStart(c)
        let isSame =
            p.range.upperBound == p.clauses.count
            && p.clauses[..<p.range.lowerBound].reduce(0) { $0 + $1.reading.count } == start
        rows = Suggestions.ordered(
            rows, predictions: isSame ? predictions(p.reading) : [], reading: p.reading, isWhole: p.isRegistered)
        guard !rows.isEmpty else { return suggestTail(c) }
        wantsSuggestion = false
        suggestion = .place(p, rows: rows)
        return []
    }

    /// 末尾の1〜2文節の候補（訂正があれば変換候補も続け、なければ予測だけ）
    mutating func suggestTail(_ c: Conversion) -> [Effect] {
        let start = tailStart(c)
        let tail = String(c.reading.dropFirst(start))
        let left = self.left + text(upTo: start).withPlainMarks
        var all: [Choice] = []
        if shownFix != nil, c.reading.last?.isBreakPunctuation == false {
            guard let l = lists[Asked(reading: tail, left: left)] else { return askList(tail, left: left) }
            all = l
        }
        wantsSuggestion = false
        let visible = String((text(upTo: buffer.kana.count) + buffer.pending).dropFirst(text(upTo: start).count))
        var at = 0
        let tails = ClauseSplitter.split(c.candidates[0].words).filter { clause in
            defer { at += clause.reading.count }
            return at >= start
        }
        let rows = Suggestions.rows(
            visible: visible, reading: tail, head: tails.count > 1 ? tails[0].reading.count : 0, choices: all,
            corrected: shownFix.flatMap { Typo.row($0, from: start) }, predictions: predictions(tail))
        // 変換候補と開始位置が合わない訂正は、単独で表示したままにする
        if shownFix == nil || rows.first?.mark == .corrected {
            suggestion =
                rows.isEmpty
                ? nil
                : .tail(
                    start: start, before: text(upTo: start),
                    shown: buffer.pending == "n" ? visible.dropLast() + "ん" : visible, rows: rows)
        }
        return []
    }

    /// 英語まじりの場合は続きの予測だけを出す
    mutating func suggestKeys() {
        guard isPaused, options.predicts, !isAfterDelete, isMixedCurrent, let all = mixedPieces else { return }
        let before = all.dropLast(2)
        let tail = all.suffix(2).flatMap(\.words)
        let rows = Suggestions.rows(
            visible: tail.surface, reading: tail.reading, choices: [], predictions: predictions(tail.reading))
        suggestion =
            rows.isEmpty
            ? nil
            : .tail(
                start: before.reduce(0) { $0 + $1.reading.count }, before: before.map(\.surface).joined(),
                shown: tail.surface, rows: rows)
    }

    // MARK: 続きの予測

    /// 子音の入力途中は続きを絞り込めないため予測しない
    mutating func askPrediction() -> [Effect] {
        guard wantsPrediction, !isConverting, !isEditingKana, kanaFrom == nil, !buffer.isLatin, buffer.isCursorAtEnd,
            buffer.pending.isEmpty || buffer.pending == "n"
        else { return [] }
        func past(_ typed: String) -> [Choice] {
            phrases.continuing(typed, limit: 2, without: options.hidden).map { Choice($0) }
        }
        let q: Prediction.Query
        if convertsRomaji || showsMixed {
            // 読みモデルは英語まじりの読みを扱えないため、過去に確定した文の続きだけを使う
            guard let all = mixedPieces else { return [] }
            let typed = all.suffix(2).flatMap(\.words).reading
            q = .init(
                reading: "", left: left + all.map(\.surface).joined().withPlainMarks, typed: typed, before: "",
                past: past(typed))
            guard !q.past.isEmpty else { return [] }
        } else {
            guard let c = conversion(pausedReading), c.reading.last?.isBreakPunctuation == false else { return [] }
            let start = tailStart(c)
            let typed = String(c.reading.dropFirst(start))
            q = .init(
                reading: c.reading, left: left, typed: typed, before: left + text(upTo: start).withPlainMarks,
                past: past(typed))
        }
        prediction = (q, [])
        wantsPrediction = false
        return [.predict(q)]
    }

    /// 読みが変わって使えなくなった予測を破棄して依頼し直す
    mutating func dropPrediction() {
        if prediction != nil {
            prediction = nil
            wantsPrediction = true
        }
    }

    /// 誤選択を防ぐため、ウィンドウの表示後に届いた予測は使わない
    public mutating func predicted(_ rows: [Choice], for q: Prediction.Query) -> [Effect] {
        guard options.predicts, prediction?.query == q, suggestion == nil else { return [] }
        prediction!.rows = rows.map(options.keeping)
        guard isPaused, !isConverting, !rows.isEmpty else { return [] }
        if convertsRomaji || isMixedCurrent {
            suggestKeys()
            return []
        }
        wantsSuggestion = true
        return suggest()
    }

    func predictions(_ typed: String) -> [Choice] {
        guard options.predicts, let p = prediction, p.query.typed == typed else { return [] }
        // 過去に確定した文には絵文字が含まれる場合がある
        return p.rows.filter {
            options.showsEmoji
                || !$0.text.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0 == "\u{FE0F}" }
        }
    }

    // MARK: 入力ミスの訂正

    /// 子音の入力途中と、かなとしても読める英単語の入力中は依頼しない
    /// 予測と違い、句読点の後でも依頼する（Apple の日本語入力と同じ）
    mutating func askFix() -> [Effect] {
        guard options.fixesTypos, !isAfterDelete, !isConverting, !isEditingKana, kanaFrom == nil, !buffer.isLatin,
            buffer.isCursorAtEnd, buffer.hasStrayLetters || english != .keys
        else { return [] }
        // 記号や全角数字があると、変換エンジンがローマ字から同じ読みを作れない
        let keys = buffer.plainKeys
        let reading = Typo.reading(of: keys)
        guard keys != askedFix, keys.allSatisfy(\.isASCII), reading.count >= Typo.shortest, reading == pausedReading
        else { return [] }
        askedFix = keys
        return [.correct(keys: keys, left: left)]
    }

    /// 入力の停止前に届いていた訂正を先頭に出す（使えない場合は nil）
    mutating func takeEarlyFix() -> [Effect]? {
        guard let e = earlyFix else { return nil }
        earlyFix = nil
        let effects = corrected(e.fix, keys: e.keys, left: e.left)
        return shownFix == nil ? nil : effects
    }

    /// 入力の停止時に変換する読み（末尾の n は「ん」とみなす）
    var pausedReading: String { buffer.kana + (buffer.pending == "n" ? "ん" : "") }

    /// 届いた訂正をサジェストウィンドウの先頭に出す（入力中の表示は変えない）
    public mutating func corrected(_ fix: Typo.Fix, keys: String, left: String) -> [Effect] {
        guard options.fixesTypos else { return [] }
        guard isPaused else {
            if keys == askedFix { earlyFix = (fix, keys, left) }
            return []
        }
        var fix = fix
        fix.words = options.keeping(ClauseSplitter.cut(fix.words.withTypedWidths))
        let now = conversion(pausedReading)
        guard isPaused, !isConverting, !isEditingKana, kanaFrom == nil, wait == nil, keys == buffer.plainKeys,
            left == self.left,
            let (start, row) = Typo.row(
                fix, clauses: now?.candidates.first.map { ClauseSplitter.split($0.words) } ?? [])
        else { return [] }
        // 入力どおりの読みで同じ表記に変換できている場合は出さない
        let visible = String(runText.dropFirst(text(upTo: start).count))
        guard row.text != visible else { return [] }
        // 変換候補はかなの読みから作るため、英語まじりの場合は訂正だけを出す
        wantsSuggestion = !convertsRomaji && !isMixedCurrent && now.map(tailStart) == start
        suggestion = .tail(
            start: start, before: text(upTo: start), shown: buffer.pending == "n" ? visible.dropLast() + "ん" : visible,
            rows: [row])
        shownFix = fix
        return suggest()
    }

    /// 候補で置き換える範囲の開始位置（末尾の1〜2文節か、候補にだけ出す登録語の先頭）
    func tailStart(_ c: Conversion) -> Int {
        let clauses = ClauseSplitter.split(c.candidates[0].words)
        var at = 0
        for clause in clauses {
            if options.listed.contains(String(c.reading.dropFirst(at))) { return at }
            at += clause.reading.count
        }
        return clauses.dropLast(isTwoClauses(clauses) ? 2 : 1).reduce(0) { $0 + $1.reading.count }
    }

    /// 末尾の記号（そうですね・・・）と句読点の後ろ（今日は、会議）は1文節だけを対象にする
    func isTwoClauses(_ clauses: [[Word]]) -> Bool {
        guard clauses.count > 1, let last = clauses.last, let end = clauses[clauses.count - 2].surface.last else {
            return false
        }
        return !last.reading.allSatisfy(\.isSign) && !end.isBreakPunctuation
    }

    mutating func takeSuggestion() -> [Effect] {
        switch suggestion {
        case .place(let p, let rows): change(p, rows: rows)
        case .tail(let start, _, let shown, let rows): takeTail(start, shown, rows)
        case nil: []
        }
    }

    mutating func takeTail(_ start: Int, _ shownText: String, _ rows: [Choice]) -> [Effect] {
        let seen = visibleSegments().dropFirst(convertedSegments.count)
        let corrected = shownFix.map { Typo.keys($0, from: start, fullWidthDigits: options.fullWidthDigits) }
        // 入力途中の子音（会議k）は候補を選ぶと捨て、↑で戻ると復元する
        var extra = ""
        if !buffer.pending.isEmpty, buffer.pending != "n", corrected == nil, !convertsRomaji {
            extra = buffer.takePending().kana
        }
        buffer.flush()
        // 英字が残って変換がない場合も、入力どおりの文節を置き換えて訂正を選べるようにする
        guard
            let pieces = (isMixedCurrent ? mixedPieces : conversion(buffer.kana).map({ pieces($0, of: buffer) }))
                ?? (corrected == nil ? nil : [Segment(keys: buffer, words: [Word(runText, buffer.kana)])])
        else { return enter(last: false) }
        var at = 0
        var before: [Segment] = []
        var tail: [Segment] = []
        for p in pieces {
            if at < start { before.append(p) } else { tail.append(p) }
            at += p.reading.count
        }
        // 見込みの低い漢字はかなで表示しているため、選ばない箇所は表示どおりにする
        at = 0
        let kept = Array(
            seen.prefix {
                at += $0.reading.count
                return at <= start
            })
        if kept.reduce(0, { $0 + $1.reading.count }) == start { before = kept }
        // 「かいぎ」を「会議k」と学習しないよう、捨てた子音は別の語にする
        let fixed = convertedSegments + before
        let whole = join(tail)
        let seenText = String(shownText.dropLast(extra.count))
        var shown = whole.surface == seenText ? Choice(whole.words) : Choice(seenText, whole.reading)
        if !extra.isEmpty { shown.words.append(Word(extra, extra)) }
        begin(fixed + [whole], focus: fixed.count)
        // begin は末尾の句読点や括弧を選ぶため、置き換える範囲の先頭に戻す
        focus = fixed.flatMap(\.splittingPunctuation).count
        replacedSegments = tail
        fixedKeys = corrected
        let above = rowsAbove(tail[0], shown: shown).map {
            var c = $0
            c.isFirstClauseOnly = tail.count > 1 && $0.text != shown.text
            return c
        }
        showWindow(above, rows)
        // 一覧に広げる場合に備えて先頭の文節の候補も依頼する
        return askList(tail[0].reading, left: leftOfFocus)
    }

    /// above は↑で戻ると見える行
    mutating func showWindow(_ above: [Choice], _ rows: [Choice]) {
        list = Popup(rows: above + rows, selected: nil, first: above.count, offset: offset(of: focus))
        list!.isSuggestion = true
        select(above.count)
    }

    func join(_ s: [Segment]) -> Segment {
        var keys = s[0].keys
        for x in s.dropFirst() { keys.append(x.keys) }
        return Segment(keys: keys, words: s.flatMap(\.words))
    }
}
