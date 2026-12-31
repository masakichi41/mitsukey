extension Session {
    // MARK: 文字の入力

    mutating func type(_ c: Character) -> [Effect] {
        var effects: [Effect] = []
        if isEditingKana, buffer.isCursorAtEnd {
            // かなに戻した部分は残して続きだけを変換する
            buffer.flush()
            if !buffer.isEmpty {
                convertedSegments.append(Segment(keys: buffer, words: [Word(buffer.kana, buffer.kana)], isKept: true))
            }
            startRun()
        } else if c.isASCII, c.isUppercase, !buffer.isLatin, !buffer.isEmpty {
            if buffer.isLatinHead { buffer.turnIntoLatin() } else { effects += freezeRun() }
        } else if !isEditingKana, !buffer.isLatin, let n = buffer.typedBeforeAddress(c), n > 0 {
            // 「これは、http:」の「これは、」は日本語のまま残す
            var rest = buffer
            if let before = rest.removeFirst(typed: n) {
                buffer = before
                effects += freezeRun()
                buffer = rest
            }
        }
        buffer.insert(c)
        if buffer.isLatin {
            live = nil
            shown = []
            dropMixed()
            english = .none
        }
        return effects + edited()
    }

    mutating func literal(_ s: String, _ typed: Character) -> [Effect] {
        if isConverting { resume() }
        // ⌥の記号を元のキー（【 なら 9）で持つと、英語まじりの変換で「9」になる
        let isSymbol = s.count == 1 && s.allSatisfy { !$0.isASCII }
        buffer.insertLiteral(s, typed: isSymbol ? Character(s) : typed)
        return edited()
    }

    mutating func startRun() {
        buffer = RomajiBuffer()
        buffer.fullWidthDigits = options.fullWidthDigits
        isEditingKana = false
        kanaFrom = nil
        live = nil
        shown = []
        judge.reset()
        dropMixed()
        askedKeys = ""
        english = .none
        trailing = nil
        opened = nil
        editedPreview = nil
        rehearsal = []
        suggestion = nil
        wantsSuggestion = false
        prediction = nil
        wantsPrediction = false
        askedFix = ""
        earlyFix = nil
    }

    /// 未確定文字列を変換済みの文節に移す
    @discardableResult
    mutating func freezeRun() -> [Effect] {
        buffer.flush()
        guard !buffer.isEmpty else { return [] }
        var effects: [Effect] = []
        if convertsRomaji, let p = mixedPieces {
            convertedSegments += p
        } else if buffer.isLatin || buffer.hasStrayLetters || showsMixed {
            let t = runText
            convertedSegments.append(Segment(keys: buffer, words: [Word(t, buffer.kana)]))
        } else if buffer.kana.count == 1 {
            convertedSegments.append(Segment(keys: buffer, words: [Word(buffer.kana, buffer.kana)]))
        } else if let c = conversion(buffer.kana) {
            convertedSegments += pieces(c, of: buffer)
        } else {
            effects = ask(buffer.kana)
            convertedSegments.append(Segment(keys: buffer, words: [Word(buffer.kana, buffer.kana)], isUnresolved: true))
        }
        startRun()
        return effects
    }

    mutating func edited() -> [Effect] {
        suggestion = nil
        wantsSuggestion = false
        prediction = nil
        wantsPrediction = false
        askedFix = ""
        earlyFix = nil
        uncertainEnglish = nil
        kanaFrom = nil
        isPaused = false
        isAfterDelete = false
        token += 1
        if isEditingKana || buffer.isLatin { return [] }
        let kana = buffer.kana
        if let l = live, !kana.hasPrefix(l.reading) {
            live = nil
            shown = []
            judge.reset()
        }
        if let m = mixedShown, !buffer.typed.hasPrefix(m.keys) { dropMixed() }
        if buffer.hasStrayLetters || !hasEnglishWord { english = .none } else if english == .none { english = .keys }
        var effects = resolveHeads() + (convertsRomaji ? [] : convertKana())
        // 日本語と判定した後も、続きの入力で英語になる場合があるため確認を続ける
        if convertsRomaji || english == .kana { effects += askKeys() }
        return effects + [.timer(.lull, token: token)]
    }

    mutating func convertKana() -> [Effect] {
        let kana = buffer.kana
        var effects: [Effect] = []
        if buffer.pending.isEmpty { effects = conversion(kana).map { apply($0) } ?? ask(kana) }
        // 末尾の n は「ん」で確定する場合に備えて先に変換する
        if buffer.pending == "n", conversion(kana + "ん") == nil { effects += ask(kana + "ん", isAhead: true) }
        return effects
    }

    func conversion(_ reading: String) -> Conversion? { conversions[Asked(reading: reading, left: left)] }

    mutating func ask(_ reading: String, isAhead: Bool = false) -> [Effect] {
        guard !reading.isEmpty, asked.insert(Asked(reading: reading, left: left)).inserted else { return [] }
        let others =
            reading.hasPrefix(buffer.kana) ? buffer.otherReadings.map { $0 + reading.dropFirst(buffer.kana.count) } : []
        return [.convert(reading: reading, left: left, isAhead: isAhead, others: others)]
    }

    mutating func askKeys() -> [Effect] {
        // 変換エンジンは sonna を「そんあ」と読むため、「そんな」は sonnna にして渡す
        let keys = buffer.plainKeys
        guard askedKeys != keys else { return [] }
        askedKeys = keys
        return [.convertKeys(keys: keys, left: left, others: buffer.otherKeys)]
    }

    mutating func askList(_ reading: String, left: String) -> [Effect] {
        guard !reading.isEmpty, askedLists.insert(Asked(reading: reading, left: left)).inserted else { return [] }
        return [.list(reading: reading, left: left)]
    }
}
