public struct Segment: Sendable, Equatable {
    var keys: RomajiBuffer
    var words: [Word]
    var isChosen = false
    /// 変換結果が届いていないためかなのまま（確定しても学習しない）
    var isUnresolved = false
    /// 学習しない（F7 の「キョウハ」や見込みが低くかなで表示した語が次から優先されるのを防ぐ）
    var isForgotten = false
    /// esc や F7、予測の選択などでユーザーが決めた表記（変換し直さない）
    var isKept = false
    public var reading: String { keys.kana }
    public var surface: String { words.surface }
    /// 実際に入力した読み（予測を選んだ場合は words の読みより短い）
    var typedReading: String?
    /// 訂正の候補を選んだ場合の訂正後のローマ字
    var fixed: RomajiBuffer?
    /// 予測や訂正の候補を、そのとおりに入力したものとして扱う
    /// 選んだ直後の esc で元の入力に戻せるよう、次の操作に進むときに適用する
    var asTyped: Segment {
        if let fixed {
            var s = self
            s.keys = fixed
            s.fixed = nil
            s.typedReading = nil
            return s
        }
        guard let typedReading, words.reading.count > typedReading.count, words.reading.hasPrefix(typedReading) else {
            return self
        }
        var s = self
        s.keys.append(RomajiBuffer(spelling: String(words.reading.dropFirst(typedReading.count))))
        s.typedReading = nil
        return s
    }

    /// 続きを入力しても変換し直さない文節
    var isDecided: Bool { isChosen || isKept || isUnresolved || keys.isLatin || hasSpelledWord }

    /// 末尾の句読点を別の文節に分ける
    var splittingPunctuation: [Segment] {
        guard let i = words.lastIndex(where: { !$0.surface.allSatisfy(\.isBreakPunctuation) }), i + 1 < words.count,
            words.reading == reading
        else { return [self] }
        let word = Array(words[...i])
        let mark = Array(words[(i + 1)...])
        let k = keys.split([word.reading.count, mark.reading.count])
        var first = self
        first.keys = k[0]
        first.words = word
        return [first, Segment(keys: k[1], words: mark)]
    }
}

extension Segment {
    /// 変換していない、かなのままの文節
    init(kana keys: RomajiBuffer, isChosen: Bool = false, isUnresolved: Bool = false, isKept: Bool = false) {
        self.init(
            keys: keys, words: [Word(keys.kana, keys.kana)], isChosen: isChosen, isUnresolved: isUnresolved,
            isKept: isKept)
    }

    /// つづりで入力した英単語を含む
    var hasSpelledWord: Bool { words.contains(where: \.isSpelled) }

    /// 隣の文節を直したときに、つないで変換し直せる
    var canRejoin: Bool { !isDecided && !keys.hasStrayLetters && words.reading == reading }
}

extension Sequence<Segment> {
    var surface: String { map(\.surface).joined() }
    var reading: String { map(\.reading).joined() }
    /// 読みの文字数の合計
    var readingCount: Int { reduce(0) { $0 + $1.reading.count } }
}
