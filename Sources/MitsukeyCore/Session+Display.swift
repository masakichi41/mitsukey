extension Session {
    // MARK: 表示

    var headText: String { convertedSegments.map(\.surface).joined() }
    var left: String { context + headText.withPlainMarks }

    /// 読みの先頭 n 文字分の表示
    func text(upTo n: Int) -> String {
        let r = Array(buffer.kana)
        var out = ""
        var at = 0
        for u in shown where u.end <= min(n, kanaFrom ?? n) {
            out += String(r[at..<u.start]) + u.surface
            at = u.end
        }
        return at < n ? out + String(r[at..<min(n, r.count)]) : out
    }

    var runText: String {
        if showsMixed, let m = mixedShown {
            var rest = RomajiBuffer()
            rest.fullWidthDigits = options.fullWidthDigits
            buffer.typed.dropFirst(m.keys.count).forEach { rest.insert($0) }
            return m.words.map(\.surface).joined() + rest.kana + rest.pending
        }
        guard buffer.isCursorAtEnd else {
            let r = Array(buffer.kana)
            return String(r[..<buffer.cursor]) + buffer.pending + String(r[buffer.cursor...])
        }
        return text(upTo: buffer.kana.count) + buffer.pending + (trailing?.surface ?? "")
    }

    public var preedit: Preedit {
        var p = composed
        for i in p.parts.indices { p.parts[i].text = options.punctuation.shown(p.parts[i].text) }
        return p
    }

    /// 句読点の設定を適用する前の表示（内部の文字列との比較に使う）
    var composed: Preedit {
        if isConverting {
            // 下線は選択中の文節とその前後の3つに分ける
            let before = segments[..<focus].map(\.surface).joined()
            let chosen = segments[focus].surface
            let after = segments[(focus + 1)...].map(\.surface).joined()
            let parts = [
                Preedit.Part(text: before, isFocused: false), .init(text: chosen, isFocused: true),
                .init(text: after, isFocused: false),
            ]
            return Preedit(
                parts: parts.filter { !$0.text.isEmpty }, selection: before.utf16.count..<(before + chosen).utf16.count)
        }
        if let editedPreview {
            let texts = [
                editedPreview.segments[..<editedPreview.edited.lowerBound],
                editedPreview.segments[editedPreview.edited],
                editedPreview.segments[editedPreview.edited.upperBound...],
            ].map { $0.map(\.surface).joined() }
            let from = texts[0].utf16.count
            return Preedit(
                parts: zip(texts, [false, true, false]).map { .init(text: $0, isFocused: $1) }.filter {
                    !$0.text.isEmpty
                }, selection: from..<(from + texts[1].utf16.count))
        }
        let run = runText
        let all = headText + run
        guard !all.isEmpty || !segmentsAfterEdit.isEmpty else { return Preedit() }
        var caret = all.utf16.count
        if !buffer.isCursorAtEnd {
            caret = (headText + String(buffer.kana.prefix(buffer.cursor)) + buffer.pending).utf16.count
        }
        if isEditing {
            let before = convertedSegments[..<editStart].map(\.surface).joined()
            let parts = [
                Preedit.Part(text: before, isFocused: false),
                .init(text: String(all.dropFirst(before.count)), isFocused: true),
                .init(text: segmentsAfterEdit.map(\.surface).joined(), isFocused: false),
            ]
            return Preedit(parts: parts.filter { !$0.text.isEmpty }, selection: caret..<caret)
        }
        // かなに戻した部分は前の文節と下線を分ける
        let cut =
            isEditingKana || kanaFrom != nil
            ? headText + text(upTo: kanaFrom ?? 0)
            : isKanaTail ? String(all.dropLast(mixedShown?.words.last?.surface.count ?? 0)) : ""
        let parts = [cut, String(all.dropFirst(cut.count))].filter { !$0.isEmpty }
        return Preedit(parts: parts.map { .init(text: $0, isFocused: false) }, selection: caret..<caret)
    }

    public var popup: Popup? {
        var p = window
        if let rows = p?.rows {
            p!.rows = rows.map {
                var c = $0
                c.words = c.words.map { Word(options.punctuation.shown($0.surface), $0.reading) }
                return c
            }
        }
        return p
    }

    private var window: Popup? {
        if isConverting { return list }
        switch suggestion {
        case .place(let p, let rows): return Popup(rows: rows, selected: nil, offset: p.before.utf16.count)
        case .tail(_, let before, _, let rows):
            return Popup(rows: rows, selected: nil, offset: (headText + before).utf16.count)
        case nil: return nil
        }
    }
}
