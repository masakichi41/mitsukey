extension Session {
    // MARK: ライブ変換

    /// 語を文節の区切りで分割し、文字幅を入力に合わせる
    static func cut(_ c: Candidate) -> Candidate {
        Candidate(words: ClauseSplitter.cut(c.words.withTypedWidths), score: c.score, kind: c.kind)
    }

    /// 変換エンジンが選んだ別の読み方に合わせる（そんあ → そんな）
    mutating func reread(as reading: String) {
        guard !isConverting, !isEditingKana, kanaFrom == nil, !buffer.kana.hasPrefix(reading),
            let b = buffer.reread(as: reading)
        else { return }
        reread(b)
    }

    mutating func reread(_ b: RomajiBuffer) {
        let n = zip(buffer.kana, b.kana).prefix { $0 == $1 }.count
        buffer = b
        judge.truncate(to: n)
        shown = shown.filter { $0.end <= n }
        if let l = live, l.reading.count > n {
            live = n == 0 ? nil : Conversion(reading: String(l.reading.prefix(n)), candidates: l.candidates, stats: nil)
        }
        suggestion = nil
        // 英語まじりの変換と予測は、変更前の読みで依頼したもの
        dropMixed()
        dropPrediction()
    }

    /// 続きを入力した後に届いても、先頭の読みが一致すれば使う
    /// asked は依頼時の読み（別の読み方の結果が返る場合がある）
    public mutating func converted(_ c: Conversion, asked reading: String? = nil, left: String) -> [Effect] {
        if let reading, reading != c.reading {
            // 依頼した読みはまだ変換していないため、再度依頼できるようにする
            asked.remove(Asked(reading: reading, left: left))
            if left == self.left { reread(as: c.reading) }
        }
        let again = convertsRomaji || english == .kana ? askKeys() : []
        func usable(_ all: [Candidate]) -> [Candidate] {
            all.filter { $0.reading == c.reading }.map { options.keeping(Self.cut($0)) }
        }
        let usable = Conversion(
            reading: c.reading, candidates: usable(c.candidates), hints: usable(c.hints), stats: c.stats,
            rereading: c.rereading.map { options.keeping(Self.cut($0)) })
        let result =
            usable.candidates.isEmpty
            ? Conversion(
                reading: c.reading, candidates: [Candidate(words: [Word(c.reading, c.reading)], score: 0)], stats: nil)
            : usable
        conversions[Asked(reading: c.reading, left: left)] = result
        var effects = again + resolveHeads()
        if left == self.left, !isConverting { effects += apply(result) }
        if let other = c.rereading, let top = c.candidates.first, top.score - other.score >= Self.clearLead,
            left == self.left, buffer.kana.hasPrefix(c.reading)
        {
            buffer.settleReadings()
        }
        if wantsPrediction { effects += askPrediction() }
        if wantsSuggestion { effects += suggest() }
        // 変換の遅れで先頭の文節が分かれた場合は、残りのローマ字で訂正を依頼し直す
        if isPaused { effects += askFix() }
        effects += rehearse { $0.converted(c, asked: reading, left: left) }
        return effects + proceed()
    }

    /// 未変換のまま移した文節に変換結果を反映する（届いていなければ依頼を返す）
    mutating func resolveHeads() -> [Effect] {
        while let i = convertedSegments.firstIndex(where: \.isUnresolved) {
            let key = Asked(
                reading: convertedSegments[i].reading,
                left: context + convertedSegments[..<i].map(\.surface).joined().withPlainMarks)
            guard let c = conversions[key] else {
                return asked.insert(key).inserted
                    ? [.convert(reading: key.reading, left: key.left, isAhead: false)] : []
            }
            let p = pieces(c, of: convertedSegments[i].keys)
            convertedSegments.replaceSubrange(i...i, with: p)
            if i < editStart { editStart += p.count - 1 }
        }
        return []
    }

    mutating func apply(_ c: Conversion) -> [Effect] {
        guard !isEditingKana, kanaFrom == nil, !convertsRomaji, buffer.kana.hasPrefix(c.reading),
            c.reading.count > (live?.reading.count ?? 0)
        else { return [] }
        dropMixed()
        live = c
        shown = c.reading.count > 1 ? judge.decide(c.candidates, c.stats) : []
        if isPaused { relax() }
        return settle()
    }

    /// 入力が止まったら語の入力が完了したとみなして漢字を表示する（子音の入力途中を除く）
    mutating func relax() {
        guard buffer.pending.isEmpty, buffer.kana.count > 1, live?.reading == buffer.kana else { return }
        shown = judge.relax()
    }

    /// 変換済みの文節が増えたら先頭から convertedSegments に移し、続きの入力で表記が変わるのを防ぐ
    mutating func settle() -> [Effect] {
        guard let l = live, let top = l.candidates.first else { return [] }
        // 登録語の読みの途中で文節を切り離すと、登録語に変換できなくなる
        guard !options.registered.contains(where: { $0.hasPrefix(l.reading) }) else { return [] }
        let clauses = ClauseSplitter.split(top.words)
        var ends: [Int] = []
        var at = 0
        for c in clauses {
            at += c.reading.count
            ends.append(at)
        }
        // 漢字を表示している最後の文節までを変換済みと数える
        let settled = shown.last.flatMap { u in ends.firstIndex { $0 >= u.end } }.map { $0 + 1 } ?? 0
        // 「することに」のようなかなの文節も、次の文節が続いていれば数に含める
        let kana = clauses.dropFirst(settled).dropLast().prefix { $0.surface == $0.reading }.count
        guard let (cuts, commits) = plan(clauses.prefix(settled), kana) else { return [] }
        if cuts {
            let n = ends[0]
            shown = judge.relax(upTo: n)
            // 表示中の漢字の途中では区切らない
            let others = l.candidates.compactMap { $0.removingFirst(n) }
            guard !shown.contains(where: { $0.start < n && n < $0.end }), !others.isEmpty else { return [] }
            // 変換より先に訂正の候補を出していた場合は、位置がずれるため作り直す
            if suggestion != nil {
                suggestion = nil
                wantsSuggestion = true
            }
            let t = text(upTo: n)
            let isSame = t == clauses[0].surface
            convertedSegments.append(
                Segment(
                    keys: buffer.removeFirst(n), words: isSame ? clauses[0] : [Word(t, clauses[0].reading)],
                    isForgotten: !isSame))
            shown = shown.compactMap {
                $0.start >= n ? Unit(start: $0.start - n, end: $0.end - n, surface: $0.surface) : nil
            }
            judge.removeFirst(n)
            let rest = Conversion(
                reading: String(l.reading.dropFirst(n)), candidates: others,
                hints: l.hints.compactMap { $0.removingFirst(n) }, stats: l.stats?.removingFirst(n))
            live = rest
            conversions[Asked(reading: rest.reading, left: left)] = rest
        }
        return (commits ? commitFirst() : [])
            + (cuts && live!.reading != buffer.kana && buffer.pending.isEmpty ? ask(buffer.kana) : [])
    }

    /// 英語まじりの場合の settle（入力中の最後の文節は変換済みに数えない）
    mutating func settleKeys() -> [Effect] {
        // 子音の入力途中では母音の入力を待つ
        guard let p = mixedPieces, let m = mixed, mixedShown?.keys == m.keys,
            let plan = plan(p.dropLast().map(\.words)[...], 0)
        else { return [] }
        var rest = buffer
        let words = Array(m.words.dropFirst(p[0].words.count))
        let n = words.reduce(m.keys.count) { $0 - $1.keys.count }
        // 切り離すと、前の語を手がかりに判定した英単語がかなに戻る場合がある（promise|.all使う）
        let cuts =
            plan.cuts && rest.removeFirst(typed: n) != nil
            && (!words.contains(where: \.isSpelled) || rest.hasStrayLetters || hasEnglishWord(in: rest))
        if cuts {
            convertedSegments.append(p[0])
            startRun()
            buffer = rest
            showMixed(words)
            english = buffer.hasStrayLetters || !hasEnglishWord ? .none : .keys
        }
        return (plan.commits && !convertedSegments.isEmpty ? commitFirst() : [])
            + (cuts && !convertsRomaji ? convertKana() : [])
    }

    /// 先頭の文節を convertedSegments に移すか（cuts）、確定するか（commits）を文節の数で決める
    func plan(_ settled: ArraySlice<[Word]>, _ kana: Int) -> (cuts: Bool, commits: Bool)? {
        // 文の途中の編集中は、esc で元の文に戻せるよう確定しない
        let commits =
            !isEditing && !isRehearsing && pendingSelection == nil && wait != .finish
            && convertedSegments.count + settled.count + kana >= Self.settledLimit
            && convertedSegments.count + settled.count > 0
        let phrases = zip(settled, settled.dropFirst()).count { ClauseSplitter.isPhraseBoundary($0.last!, $1[0]) } + 1
        let cuts = phrases > Self.movableLimit || commits && convertedSegments.isEmpty
        return cuts || commits ? (cuts, commits) : nil
    }

    mutating func commitFirst() -> [Effect] {
        // 確定した文節が保存した状態に残ると、esc で戻したときに二重になる
        stateBeforeConversion = nil
        let done = convertedSegments.removeFirst()
        committed.append(done)
        typed.append(done.surface.withPlainMarks)
        return [.insert(options.punctuation.shown(done.surface))]
    }

    func pieces(_ c: Conversion, of keys: RomajiBuffer) -> [Segment] {
        let clauses = ClauseSplitter.split(c.candidates[0].words)
        return zip(keys.split(clauses.map(\.reading.count)), clauses).map { Segment(keys: $0, words: $1) }
    }

    // MARK: 英語まじりの変換

    /// かなにできない英字か英単語を含むため、ローマ字のまま変換する
    var convertsRomaji: Bool { buffer.hasStrayLetters || english == .keys }
    var hasEnglishWord: Bool { hasEnglishWord(in: buffer) }
    func hasEnglishWord(in b: RomajiBuffer) -> Bool {
        EnglishWords.occurs(in: b.typed) || options.latinWords.contains(where: b.typed.contains)
    }
    /// 英語まじりの変換結果を表示中
    var showsMixed: Bool { mixedShown.map { buffer.typed.hasPrefix($0.keys) } ?? false }
    /// 入力したすべてが表示中の英語まじりの変換結果に含まれる
    var isMixedCurrent: Bool { mixedShown?.keys == buffer.typed && mixed?.keys == buffer.typed }

    mutating func dropMixed() {
        mixed = nil
        mixedShown = nil
        answeredKeys = ""
    }

    /// 変換エンジンを介さず作った結果を、届いた結果と同じように扱う
    mutating func showMixed(_ words: [KeyWord]) {
        let keys = words.map(\.keys).joined()
        mixed = (keys, words)
        mixedShown = mixed
        askedKeys = keys == buffer.typed ? buffer.plainKeys : keys
        answeredKeys = keys
    }

    /// plainKeys での語の範囲を実際の入力の範囲に戻す（現在の読み方と合わなければ nil）
    func typedKeys(_ words: [KeyWord], plain: String) -> (keys: String, words: [KeyWord])? {
        guard buffer.plainKeys.hasPrefix(plain) else { return nil }
        let to = buffer.typedOffsets
        let typed = Array(buffer.typed)
        var at = 0
        var out: [KeyWord] = []
        for w in words {
            let from = at
            at += w.keys.count
            guard at <= plain.count, to[from] < to[at] else { return nil }
            out.append(KeyWord(w.surface, keys: String(typed[to[from]..<to[at]])))
        }
        return (String(typed[..<to[plain.count]]), out)
    }

    /// 英語まじりの変換結果を受け取る（英字を含む場合だけ使う）
    /// asked は依頼時のローマ字（別の読み方の結果が返ったら buffer の読みも合わせる）
    public mutating func convertedKeys(_ words: [KeyWord], keys plain: String, asked: String? = nil, left: String)
        -> [Effect]
    {
        if isOpen { return rehearse { $0.convertedKeys(words, keys: plain, asked: asked, left: left) } + proceed() }
        if !isConverting, !isEditingKana, left == self.left, recheckedKeys == buffer.typed,
            asked ?? plain == buffer.plainKeys
        {
            return recheck(words, plain) + proceed()
        }
        guard !isConverting, !isEditingKana, kanaFrom == nil, left == self.left, convertsRomaji || english == .kana
        else {
            return proceed()
        }
        // かなの変換を表示中は、英語が見つかった場合だけ読み方を合わせる（notionno → Notion|の）
        let isListed = words.contains { EnglishWords.isDoubtful($0.surface.lowercased()) != nil }
        if let asked, asked != plain, convertsRomaji || isListed, !buffer.plainKeys.hasPrefix(plain),
            let b = buffer.reread(keys: plain)
        {
            reread(b)
            // 現在の読み方の結果が届いているため、依頼し直さない
            if b.plainKeys == plain { askedKeys = plain }
        }
        guard let (keys, words) = typedKeys(words, plain: plain) else { return proceed() }
        let isLatest = keys == buffer.typed
        if isLatest { answeredKeys = keys }
        var effects: [Effect] = []
        // 英語から日本語に変わった場合（camer → カメラ）に「Camerあ」と表示されるのを防ぐ
        let isOver = isLatest && buffer.hasStrayLetters && mixedShown != nil
        let usable = KeyWord.usable(words, registered: options.registered, allowsKana: isOver).map {
            options.keeping(keepingNumberMarks($0))
        }
        let isEnglish = usable.map(isEnglish) ?? false
        if isLatest { uncertainEnglish = isEnglish == nil ? usable.map { (keys, $0) } : nil }
        if let words = usable, isEnglish == true {
            if english == .kana, isLatest {
                english = .keys
                suggestion = nil
                wantsSuggestion = false
                dropPrediction()
            }
            if convertsRomaji, keys.count >= (mixed?.keys.count ?? 0) {
                mixed = (keys, words)
                // 「nn」で入力した「ん」も語の終わりとみなす
                if KeyWord.isSettled(words) || isLatest && buffer.pending.isEmpty && (isPaused || keys.hasSuffix("nn"))
                {
                    mixedShown = mixed
                }
                if isLatest {
                    effects = settleKeys()
                    suggestKeys()
                }
            }
        } else if isLatest, english == .keys {
            english = .kana
            dropMixed()
            answeredKeys = keys
            dropPrediction()
            effects = convertKana()
        }
        if wantsPrediction { effects += askPrediction() }
        return effects + proceed()
    }

    /// すべてかなとしても読める場合は、既知の英単語があるときだけ英語とみなす（未確定なら nil）
    /// 変換エンジンは入力途中の howait（ホワイト）も未知のつづりとして返す
    private func isEnglish(_ words: [KeyWord]) -> Bool? {
        if buffer.hasStrayLetters { return true }
        let own = words.indices.filter {
            EnglishWords.isDoubtful(words[$0].surface.lowercased()) != nil
                || options.registered.contains(words[$0].keys)
        }
        guard !own.isEmpty else { return false }
        return isPaused
            || own.contains { $0 < words.count - 1 || EnglishWords.isDoubtful(words[$0].surface.lowercased()) != true }
            ? true : nil
    }

    /// 削除後に確認し直した結果を、末尾の英単語が表示より長く読める場合だけ使う
    private mutating func recheck(_ words: [KeyWord], _ plain: String) -> [Effect] {
        recheckedKeys = ""
        guard
            let words = typedKeys(words, plain: plain).flatMap({
                KeyWord.usable($0.words, registered: options.registered)
            }).map({ options.keeping(keepingNumberMarks($0)) }),
            let new = words.last, new.isSpelled
        else { return [] }
        // 既知の英単語を未知のつづりに替えない（「衣view」→「eview」）
        func isKnown(_ w: KeyWord) -> Bool { EnglishWords.isDoubtful(w.surface.lowercased()) != nil }
        // 未知のつづり（Merges）の先頭の大文字は、消して既知の語（merge）になったら残さない
        if isMixedCurrent, var shown = mixedShown?.words, let old = shown.last, old.keys == new.keys,
            new.surface != old.surface, new.surface == new.keys, old.surface.dropFirst() == new.surface.dropFirst()
        {
            shown[shown.count - 1].surface = new.surface
            showMixed(shown)
            return []
        }
        if isMixedCurrent, let old = mixedShown?.words.last, old.isSpelled,
            old.keys.count >= new.keys.count || isKnown(old) && !isKnown(new)
        {
            return []
        }
        // 日本語の文節を消しただけの場合（Reactで画面 → がめ）を除く
        if isMixedCurrent, let shown = mixedShown?.words, EnglishWords.isDoubtful(new.surface.lowercased()) != false {
            var at = 0
            let start = buffer.typed.count - new.keys.count
            let covered = shown.filter { w in
                defer { at += w.keys.count }
                return at + w.keys.count > start
            }
            guard covered.contains(where: \.isLatin) else { return [] }
            // 助詞で分かれた箇所（React|で|Swif）をまたいで1語にしない
            if zip(covered, covered.dropFirst()).contains(where: {
                $0.isSpelled && $1.surface == $1.kana && ClauseSplitter.isAttached($1.surface)
            }) {
                return []
            }
        }
        switch isEnglish(words) {
        case true?:
            kanaFrom = nil
            showMixed(words)
            english = buffer.hasStrayLetters ? .none : .keys
        case nil: uncertainEnglish = (buffer.typed, words)
        default: break
        }
        return []
    }

    mutating func takeHeld() {
        guard let h = uncertainEnglish, h.keys == buffer.typed, !isConverting, !isEditingKana, kanaFrom == nil else {
            return
        }
        uncertainEnglish = nil
        english = .keys
        dropPrediction()
        mixed = h
        mixedShown = h
        answeredKeys = h.keys
    }

    /// 数字や名前の中の記号を入力どおりに残す（1.5、index.ts、claude-3.5）
    /// 数字だけにはさまれた「/」は変えない（Apple の日本語入力と同じく 12/25 は「12・25」）
    func keepingNumberMarks(_ words: [KeyWord]) -> [KeyWord] {
        var marks: [Int: Character] = [:]
        var at = 0
        for e in buffer.elements {
            if e.typed.count == 1, e.kana.count == 1, let c = e.typed.first, let usual = RomajiTable.symbols[c],
                e.kana != usual
            {
                marks[at] = e.kana.first!
            }
            at += e.typed.count
        }
        at = 0
        var out = words.map { w in
            defer { at += w.keys.count }
            var s = Array(w.surface)
            guard s.count == w.keys.count else { return w }
            for i in s.indices { if let m = marks[at + i] { s[i] = m } }
            return KeyWord(String(s), keys: w.keys)
        }
        func isPlain(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }
        for i in out.indices
        where out[i].keys.count == 1 && "./-_".contains(out[i].keys) && out[i].surface != out[i].keys {
            let left = out[..<i].map(\.surface).joined().reversed().prefix(while: isPlain)
            let right = out[(i + 1)...].map(\.surface).joined().prefix(while: isPlain)
            guard !left.isEmpty, !right.isEmpty, left.contains(where: \.isLetter) || right.contains(where: \.isLetter)
            else { continue }
            out[i].surface = out[i].keys
            // 「.」の後ろがすべて大文字で返る場合（index.TS）は入力どおりに戻す
            if out[i].keys == ".", i + 1 < out.count, out[i + 1].isSpelled,
                out[i + 1].surface == out[i + 1].keys.uppercased()
            {
                out[i + 1].surface = out[i + 1].keys
            }
        }
        return out
    }

    var mixedPieces: [Segment]? { mixed.flatMap { $0.keys == buffer.typed ? pieces($0) : nil } }

    /// 後ろに続けて入力した分は、かなのまま1つの文節にまとめる
    func pieces(_ m: (keys: String, words: [KeyWord])) -> [Segment]? {
        // かなに戻した箇所を前の語とつなげると、続けて消したときに前の文節まで変わる
        let groups = isKanaTail ? KeyWord.clauses(m.words.dropLast()) + [m.words.suffix(1)] : KeyWord.clauses(m.words)
        let rest = buffer.typed.count - m.keys.count
        var flushed = buffer
        flushed.flush()
        guard buffer.typed.hasPrefix(m.keys),
            let keys = flushed.split(
                typed: groups.map { $0.reduce(0) { $0 + $1.keys.count } } + (rest > 0 ? [rest] : []))
        else { return nil }
        var readings = KeyWord.readings(m.words)[...]
        return zip(keys, groups).enumerated().map { n, piece in
            let (k, g) = piece
            // 数字の「.」や⌥の記号はローマ字から読み直すと別の文字になるため、入力済みの文字を使う
            let own = k.split(typed: g.map(\.keys.count))
            return Segment(
                keys: k,
                words: g.indices.map { i in
                    let r = readings.removeFirst()
                    return Word(g[i].surface, g[i].isSpelled ? r : own?[i].kana ?? r)
                }, isForgotten: isKanaTail && n == groups.count - 1)
        } + keys.dropFirst(groups.count).map { Segment(keys: $0, words: [Word($0.kana, $0.kana)], isUnresolved: true) }
    }
}
