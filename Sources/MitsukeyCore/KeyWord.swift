/// ローマ字のまま変換した結果の1語（keys はその語に対応するキー入力）
public struct KeyWord: Sendable, Equatable, Codable {
    public var surface: String
    public var keys: String
    public init(_ surface: String, keys: String) {
        self.surface = surface
        self.keys = keys
    }

    /// 「Tシャツ」や、入力途中の「しk」も含む
    public var isLatin: Bool { surface.contains { $0.isASCII && $0.isLetter } }
    private var isWord: Bool { surface.allSatisfy(\.isASCII) }
    /// つづりのまま入力した英単語（konthinyu- から変換した continue は含まない）
    var isSpelled: Bool { isLatin && surface.lowercased().filter(\.isLetter) == keys.lowercased().filter(\.isLetter) }

    /// 英語混じりの変換として使えない結果は nil
    /// registered は登録語の読み（addr → 住所 のような語は、英字を含まなくても使う）
    static func usable(_ words: [KeyWord], registered: Set<String> = [], allowsKana: Bool = false) -> [KeyWord]? {
        guard allowsKana && !words.isEmpty || words.contains(where: { $0.isLatin || registered.contains($0.keys) }),
            !words.contains(where: {
                $0.surface.unicodeScalars.contains {
                    (0xFF21...0xFF3A).contains($0.value) || (0xFF41...0xFF5A).contains($0.value)
                }
            })
        else { return nil }
        // ⌥ で入力した記号は、変換エンジンが［を [ に変えても入力どおりにする
        var out = words.map { w in
            w.keys.count == 1 && !w.keys.allSatisfy(\.isASCII) ? KeyWord(w.keys, keys: w.keys) : w
        }
        // 英単語に次のかなの先頭が付いた場合（middleウ|ェ）は、キー入力に合わせて区切り直す
        for i in out.indices.dropLast() where !out[i + 1].isLatin {
            let spelled = String(out[i].surface.prefix { $0.isASCII })
            if spelled.count < out[i].surface.count, spelled.lowercased() == out[i].keys.lowercased() {
                out[i + 1].surface = out[i].surface.dropFirst(spelled.count) + out[i + 1].surface
                out[i].surface = spelled
            }
        }
        // 末尾に残った「イ」のような1文字はかなに戻す
        if let l = out.last, l.surface.count == 1, l.surface.first!.isKatakanaLetter, l.kana.count == 1 {
            out[out.count - 1].surface = l.kana
        }
        return out
    }

    /// 表示してよいか（子音の入力途中と、表記が決まっていない英単語は表示しない）
    static func isSettled(_ words: [KeyWord]) -> Bool {
        guard let l = words.last, let c = l.keys.last else { return false }
        if l.isLatin, l.isWord { return l.keys.count >= 4 && l.surface != l.keys.uppercased() }
        // ⌥ で入力した記号も語の終わりとみなす
        return "aiueo-,.!?".contains(c) || !c.isASCII
    }

    /// 「katta」が kat と ta に分かれた場合の t は「っ」と読む
    static func readings(_ words: [KeyWord]) -> [String] {
        words.indices.map { i in
            let w = words[i]
            if w.isSpelled { return w.keys }
            guard let end = w.keys.last, end != "n", !"aiueo".contains(end), end.isLetter, i + 1 < words.count,
                words[i + 1].keys.first == end
            else { return w.kana }
            return KeyWord("", keys: String(w.keys.dropLast())).kana + "っ"
        }
    }

    /// つづりで入力した英単語を含む文節を、キー入力つきの語に戻す
    static func words(of s: Segment) -> [KeyWord]? {
        guard s.words.contains(where: \.isSpelled) else { return nil }
        return words(s.words[...], Substring(s.keys.typed))
    }

    /// 「ん」は n でも nn でも入力できるため、残りの語も読みどおりに分けられる位置を探す
    private static func words(_ words: ArraySlice<Word>, _ keys: Substring) -> [KeyWord]? {
        guard let w = words.first else { return keys.isEmpty ? [] : nil }
        let ends =
            keys.hasPrefix(w.reading)
            ? [w.reading.count]
            : (0...keys.count).filter { KeyWord("", keys: String(keys.prefix($0))).kana == w.reading }
        for n in ends {
            if let rest = self.words(words.dropFirst(), keys.dropFirst(n)) {
                return [KeyWord(w.surface, keys: String(keys.prefix(n)))] + rest
            }
        }
        return nil
    }

    var kana: String {
        var b = RomajiBuffer()
        keys.forEach { b.insert($0) }
        b.flush()
        return b.kana
    }

    static func variants(_ typed: String) -> [String] {
        [typed, typed.prefix(1).uppercased() + typed.dropFirst(), typed.uppercased(), typed.lowercased()]
    }

    /// 英単語は1文節にし、直後の「を」「の」などをつなげる
    static func clauses(_ words: [KeyWord]) -> [[KeyWord]] {
        var out: [[KeyWord]] = []
        var plain: [KeyWord] = []
        func flush() {
            guard !plain.isEmpty else { return }
            // ClauseSplitter が語を分割した場合は、元の語と対応しなくなるため使わない
            let groups = ClauseSplitter.split(plain.map { Word($0.surface, $0.kana) })
            if groups.reduce(0, { $0 + $1.count }) == plain.count {
                var rest = plain[...]
                for g in groups {
                    out.append(Array(rest.prefix(g.count)))
                    rest = rest.dropFirst(g.count)
                }
            } else {
                out.append(plain)
            }
            plain = []
        }
        for w in words {
            if w.isLatin {
                flush()
                out.append([w])
            } else if plain.isEmpty, out.last?.contains(where: \.isLatin) == true, w.surface == w.kana,
                ClauseSplitter.isAttached(w.surface)
            {
                out[out.count - 1].append(w)
            } else {
                plain.append(w)
            }
        }
        flush()
        return out
    }
}
