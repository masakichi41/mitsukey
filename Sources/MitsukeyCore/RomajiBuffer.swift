/// ローマ字入力をかなに変換する（英字に戻せるよう、入力したキーも残す）
public struct RomajiBuffer: Sendable, Equatable {
    struct Element: Sendable, Equatable {
        var kana: String
        var typed: String
        /// 「まcぼ」の c のように、かなに変換できずに残った英字
        var isStray = false
        /// 「ん+あ」か「ん+な」かが確定した「ん」
        var isSettled = false
    }

    /// カーソルの前と後ろ
    private var before: [Element] = []
    private var after: [Element] = []
    /// まだかなに変換できないキー入力（カーソル位置にある）
    public private(set) var pending = ""
    /// 大文字の入力後は、英字をそのまま入力する
    private(set) var isLatin = false
    var fullWidthDigits = false

    public init() {}

    init(typing keys: some Sequence<Character>, fullWidthDigits: Bool) {
        self.fullWidthDigits = fullWidthDigits
        keys.forEach { insert($0) }
    }

    /// 半角英字の候補に表示されるため、一般的なローマ字にする（きょ → kyo、っか → kka）
    init(spelling reading: String) {
        let r = reading.map(String.init)
        var i = 0
        while i < r.count {
            let pair = i + 1 < r.count ? RomajiTable.pairSpelling[r[i] + r[i + 1]] : nil
            if let pair {
                before.append(.init(kana: r[i] + r[i + 1], typed: pair))
                i += 2
                continue
            }
            // 次が母音や n の場合は子音を重ねられないため、「っ」を単独で入力する
            let next =
                i + 1 < r.count && r[i + 1] != "っ"
                ? (i + 2 < r.count ? RomajiTable.pairSpelling[r[i + 1] + r[i + 2]] : nil)
                    ?? RomajiTable.spelling[r[i + 1]] : nil
            if r[i] == "っ", let c = next?.first, c.isLetter, !"aiueon".contains(c) {
                before.append(.init(kana: "っ", typed: String(c)))
            } else {
                before += Self.spelled(r[i])
            }
            i += 1
        }
    }

    var elements: [Element] { before + after }
    var isEmpty: Bool { before.isEmpty && after.isEmpty && pending.isEmpty }
    public var kana: String { elements.map(\.kana).joined() }
    var typed: String { before.map(\.typed).joined() + pending + after.map(\.typed).joined() }
    var hasStrayLetters: Bool { before.contains(where: \.isStray) || after.contains(where: \.isStray) }
    var cursor: Int { before.reduce(0) { $0 + $1.kana.count } }
    var isCursorAtEnd: Bool { after.isEmpty }
    /// 入力途中の子音が残っている（末尾の n は「ん」になるため数えない）
    var hasHalfConsonant: Bool { !pending.isEmpty && pending != "n" }
    /// 末尾の n を「ん」とみなした読み
    var kanaWithFinalN: String { kana + (pending == "n" ? "ん" : "") }

    public mutating func insert(_ ch: Character) {
        if ch.isASCII, ch.isUppercase {
            flush()
            isLatin = true
        }
        if isLatin {
            before.append(.init(kana: String(ch), typed: String(ch)))
            return
        }
        pending.append(ch)
        reduce()
        if Self.addresses.contains(where: typed.hasSuffix) { turnIntoLatin() }
    }

    mutating func insertLiteral(_ kana: String, typed: Character) {
        flush()
        before.append(.init(kana: kana, typed: String(typed)))
    }

    /// 「iPhone」の i や「macOS」の mac のように、続く大文字と合わせて英字とみなせるか
    var isLatinHead: Bool {
        after.isEmpty && before.count <= 2 && !isLatin
            && (["i", "e"].contains(typed) || !pending.isEmpty && !pending.hasPrefix("n"))
    }

    /// URL などを入力したら、全体を英字に切り替える（Apple の日本語入力と同じ）
    private static let addresses = ["http:", "https:", "www.", "file:", "ftp:", "mailto:"]
    /// c の入力で addresses と一致する場合に、その前にあるキーの数
    func typedBeforeAddress(_ c: Character) -> Int? {
        let t = typed + String(c)
        return Self.addresses.filter(t.hasSuffix).map { t.count - $0.count }.min()
    }

    mutating func takePending() -> RomajiBuffer {
        var piece = RomajiBuffer()
        piece.pending = pending
        piece.flush()
        pending = ""
        return piece
    }

    mutating func turnIntoLatin() {
        let t = typed
        before = t.map { .init(kana: String($0), typed: String($0)) }
        after = []
        pending = ""
        isLatin = true
    }

    mutating func deleteBackward() {
        if !pending.isEmpty {
            pending.removeLast()
        } else if var last = before.popLast() {
            last.kana.removeLast()
            // 「きゃ」を「き」にするとキー入力との対応が崩れるため、ローマ字を作り直す
            if !last.kana.isEmpty { before += Self.spelled(last.kana) }
            separate()
        }
        if isEmpty { isLatin = false }
    }

    /// 「った」の「た」を削除した後などに、残った「っ」が続きの文字とつながるのを防ぐ
    mutating func separate() {
        if let l = before.last, l.kana == "っ" && l.typed.count == 1 || l.kana == "ん" && l.typed == "n" {
            before[before.count - 1] = Self.spelled(l.kana)[0]
        }
    }

    /// 末尾の n を「ん」にし、ほかの子音は英字として残す（keepsN なら n も英字）
    public mutating func flush(keepsN: Bool = false) {
        guard !pending.isEmpty else { return }
        if pending == "n", !keepsN {
            before.append(.init(kana: "ん", typed: "n"))
        } else {
            for c in pending { before.append(.init(kana: String(c), typed: String(c), isStray: c.isLetter)) }
        }
        pending = ""
    }

    mutating func unflush(_ keys: String) {
        guard before.suffix(keys.count).map(\.typed).joined() == keys else { return }
        before.removeLast(keys.count)
        pending = keys
    }

    /// GitHubの → G i t H u b の のように、英単語は表示どおりの1文字ずつにする
    init(showing words: [KeyWord]) {
        for w in words {
            if w.isSpelled, w.surface.count == w.keys.count {
                before += zip(w.surface, w.keys).map { .init(kana: String($0), typed: String($1)) }
            } else {
                before += Self(typing: w.keys, fullWidthDigits: false).elements
            }
        }
    }

    var isAtLetter: Bool { (before.last ?? after.first)?.kana.allSatisfy(\.isLatinLetter) == true }

    var isHalfTyped: Bool { elements.allSatisfy(\.isStray) && RomajiTable.prefixes.contains(typed) }

    // MARK: 「nn」の読み分け

    /// sonna（そんな）や rennai（れんあい）のように、2通りに読める「ん」の位置
    /// 「ん」で始まる語はほとんど無いため、先頭の nna は「んあ」に固定する
    private var ambiguous: [Int] {
        guard after.isEmpty, !isLatin else { return [] }
        return before.indices.dropFirst().dropLast().filter { i in
            !before[i].isSettled
                && (before[i].typed == "nn"
                    && ["a", "i", "u", "e", "o", "ya", "yu", "yo"].contains(before[i + 1].typed)
                    || isShortened(i) && canLengthen(i))
        }
    }

    /// nyi（にぃ）は、n を除いた yi がローマ字に無いため「ん+い」とは読み替えられない
    private func canLengthen(_ i: Int) -> Bool { RomajiTable.map[String(before[i + 1].typed.dropFirst())] != nil }

    /// n を1つ省いた「ん+な」（sonna → そんな）
    private func isShortened(_ i: Int) -> Bool {
        guard before[i].typed == "n", i + 1 < before.count else { return false }
        let next = before[i + 1].typed
        return next.count > 1 && next.first == "n" && next != "nn"
    }

    /// 「んあ」と「んな」を入れ替える
    private func rereading(at i: Int) -> RomajiBuffer {
        var b = self
        let isLong = before[i].typed == "nn"
        let next = isLong ? "n" + before[i + 1].typed : String(before[i + 1].typed.dropFirst())
        b.before[i].typed = isLong ? "n" : "nn"
        b.before[i + 1] = .init(kana: RomajiTable.map[next]!, typed: next)
        return b
    }

    /// 計算量を抑えるため、末尾に近い2か所だけを調べる
    var otherReadings: [String] { ambiguous.suffix(2).filter { kana(after: $0) <= 8 }.map { rereading(at: $0).kana } }

    private func kana(after i: Int) -> Int { before[(i + 2)...].reduce(0) { $0 + $1.kana.count } }

    /// スコアに明確な差が付いた後に呼び、以降の読み分けの計算を省く
    mutating func settleReadings() { for i in ambiguous where kana(after: i) >= 3 { before[i].isSettled = true } }

    /// 先頭が reading と一致する読み方（無ければ nil）
    func reread(as reading: String) -> RomajiBuffer? {
        func fits(_ b: RomajiBuffer, upTo i: Int) -> Bool {
            zip(b.before[...i].map(\.kana).joined(), reading).allSatisfy { $0 == $1 }
        }
        var b = self
        for i in ambiguous where !fits(b, upTo: i + 1) { b = b.rereading(at: i) }
        return fits(b, upTo: b.before.count - 1) ? b : nil
    }

    /// sonna（そんな）を sonnna にした、読みが1通りに決まるキー入力
    var plainKeys: String {
        before.indices.map { i in isShortened(i) ? "nn" : before[i].typed }.joined() + pending
            + after.map(\.typed).joined()
    }

    /// 英語混じりの変換で otherReadings の代わりに使う
    var otherKeys: [String] { ambiguous.suffix(2).filter { kana(after: $0) <= 8 }.map { rereading(at: $0).plainKeys } }

    func reread(keys: String) -> RomajiBuffer? {
        var b = self
        for i in ambiguous
        where !zip(b.before[...(i + 1)].indices.map({ b.isShortened($0) ? "nn" : b.before[$0].typed }).joined(), keys)
            .allSatisfy({ $0 == $1 })
        { b = b.rereading(at: i) }
        return b.plainKeys.hasPrefix(keys) ? b : nil
    }

    /// plainKeys の各位置に対応する typed の位置（補った n は直前の n と同じ位置）
    var typedOffsets: [Int] {
        var out = [0]
        var at = 0
        for i in before.indices {
            if isShortened(i) {
                at += 1
                out += [at, at]
            } else {
                for _ in before[i].typed {
                    at += 1
                    out.append(at)
                }
            }
        }
        for _ in pending + after.map(\.typed).joined() {
            at += 1
            out.append(at)
        }
        return out
    }

    // MARK: カーソル

    mutating func moveCursor(by d: Int) {
        flush()
        for _ in 0..<abs(d) {
            if d < 0 {
                guard let e = before.popLast() else { return }
                let parts = e.kana.count > 1 ? Self.spelled(e.kana) : [e]
                before += parts.dropLast()
                after.insert(parts.last!, at: 0)
            } else {
                guard !after.isEmpty else { return }
                let e = after.removeFirst()
                let parts = e.kana.count > 1 ? Self.spelled(e.kana) : [e]
                before.append(parts[0])
                after = parts.dropFirst() + after
            }
        }
    }

    mutating func moveCursorToStart() {
        flush()
        after = before + after
        before = []
    }
    mutating func moveCursorToEnd() {
        flush()
        before += after
        after = []
    }

    mutating func removeFirst(_ n: Int) -> RomajiBuffer {
        let parts = split([n, kana.count - n])
        let old = pending
        self = parts[1]
        pending = old
        return parts[0]
    }

    mutating func removeFirst(typed n: Int) -> RomajiBuffer? {
        let old = pending
        guard let parts = split(typed: [n, elements.reduce(0) { $0 + $1.typed.count } - n]) else { return nil }
        self = parts[1]
        pending = old
        return parts[0]
    }

    // MARK: 文節ごとの切り分け

    /// 「きゃ」の途中で分割する場合は、1文字ずつのローマ字に直す
    func split(_ counts: [Int]) -> [RomajiBuffer] {
        var rest = elements
        var out: [RomajiBuffer] = []
        for n in counts {
            var piece = RomajiBuffer()
            var left = n
            piece.isLatin = isLatin
            piece.fullWidthDigits = fullWidthDigits
            while left > 0, let e = rest.first {
                rest.removeFirst()
                if e.kana.count > left {
                    let parts = Self.spelled(e.kana)
                    piece.before += parts.prefix(left)
                    rest = parts.dropFirst(left) + rest
                    left = 0
                } else {
                    piece.before.append(e)
                    left -= e.kana.count
                }
            }
            out.append(piece)
        }
        return out
    }

    /// commit|sita の tsi（つぃ）のように区切りをまたぐ場合は、前を英字に戻し、後ろを読み直す
    func split(typed counts: [Int]) -> [RomajiBuffer]? {
        var rest = elements
        var out: [RomajiBuffer] = []
        for n in counts {
            var piece = RomajiBuffer()
            var left = n
            piece.fullWidthDigits = fullWidthDigits
            while left > 0, let e = rest.first {
                rest.removeFirst()
                if e.typed.count > left {
                    var half = RomajiBuffer(typing: e.typed.prefix(left), fullWidthDigits: fullWidthDigits)
                    var next = RomajiBuffer(typing: e.typed.dropFirst(left), fullWidthDigits: fullWidthDigits)
                    while !next.pending.isEmpty, let f = rest.first {
                        rest.removeFirst()
                        f.typed.forEach { next.insert($0) }
                    }
                    half.flush()
                    next.flush()
                    piece.before += half.before
                    rest = next.before + rest
                    left = 0
                } else {
                    piece.before.append(e)
                    left -= e.typed.count
                }
            }
            out.append(piece)
        }
        return rest.isEmpty ? out : nil
    }

    mutating func append(_ other: RomajiBuffer) {
        flush()
        before += after + other.elements
        after = []
        pending = other.pending
    }

    func keystrokes(in range: Range<Int>) -> String {
        split([range.lowerBound, range.count])[1].elements.map(\.typed).joined()
    }

    private static func spelled(_ kana: String) -> [Element] {
        kana.map { .init(kana: String($0), typed: RomajiTable.spelling[String($0)] ?? String($0)) }
    }

    /// 「1.5」「10:30」「3-4」「1,000」の記号を数値の一部として扱う（Apple の日本語入力と同じ）
    private mutating func joinNumber() {
        let n = before.count
        func isDigit(_ i: Int) -> Bool { i >= 0 && before[i].typed.count == 1 && before[i].typed.first!.isNumber }
        func join(_ i: Int, _ marks: String) {
            if before[i].typed.count == 1, marks.contains(before[i].typed) {
                before[i].kana = fullWidthDigits && before[i].typed == "-" ? "−" : before[i].typed
            }
        }
        if n >= 3, isDigit(n - 3) { join(n - 2, fullWidthDigits ? ".-" : ".:-") }
        if n >= 5, isDigit(n - 2), isDigit(n - 3), isDigit(n - 5) { join(n - 4, ",") }
    }

    private mutating func reduce() {
        while !pending.isEmpty {
            if let kana = RomajiTable.map[pending] {
                before.append(.init(kana: kana, typed: pending))
                pending = ""
                return
            }
            if RomajiTable.prefixes.contains(pending) { return }
            let cs = Array(pending)
            if cs.count >= 2, cs[0] == "n" {
                before.append(.init(kana: "ん", typed: "n"))
            } else if cs.count >= 2, cs[0] == cs[1], cs[0].isLetter, !"aiueo".contains(cs[0]) {
                before.append(.init(kana: "っ", typed: String(cs[0])))
            } else if let v = cs[0].wholeNumberValue, cs[0].isASCII {
                before.append(
                    .init(
                        kana: fullWidthDigits ? String(Character(Unicode.Scalar(0xFF10 + UInt32(v))!)) : String(cs[0]),
                        typed: String(cs[0])))
                joinNumber()
            } else {
                before.append(.init(kana: String(cs[0]), typed: String(cs[0]), isStray: cs[0].isLetter))
            }
            pending.removeFirst()
        }
    }
}

/// Apple の RomajiRule_Default.txt と KeySetting_Default.plist に合わせている（テストで確認）
enum RomajiTable {
    static let map: [String: String] = {
        var m: [String: String] = [:]
        func row(_ prefixes: String, _ kana: String) {
            for p in prefixes.split(separator: " ", omittingEmptySubsequences: false) {
                for (v, k) in zip("aiueo", kana.split(separator: " ")) where k != "_" { m[p + String(v)] = String(k) }
            }
        }
        func small(_ prefix: String, _ head: String, _ tails: String = "ぁ ぃ ぅ ぇ ぉ") {
            for (v, t) in zip("aiueo", tails.split(separator: " ")) {
                m[prefix + String(v)] = t == "_" ? head : head + t
            }
        }
        let y = "ゃ ぃ ゅ ぇ ょ"
        row("", "あ い う え お")
        row("k", "か き く け こ")
        row("s", "さ し す せ そ")
        row("t", "た ち つ て と")
        row("n", "な に ぬ ね の")
        row("h", "は ひ ふ へ ほ")
        row("m", "ま み む め も")
        row("y", "や _ ゆ いぇ よ")
        row("r", "ら り る れ ろ")
        row("w", "わ うぃ う うぇ を")
        row("g", "が ぎ ぐ げ ご")
        row("z", "ざ じ ず ぜ ぞ")
        row("d", "だ ぢ づ で ど")
        row("b", "ば び ぶ べ ぼ")
        row("p", "ぱ ぴ ぷ ぺ ぽ")
        row("l x", "ぁ ぃ ぅ ぇ ぉ")
        row("ly", "ゃ _ ゅ ぇ ょ")
        row("xy", "ゃ _ ゅ _ ょ")
        for (p, h) in [
            ("ky", "き"), ("sy", "し"), ("cy", "ち"), ("ty", "ち"), ("ny", "に"), ("hy", "ひ"), ("my", "み"), ("ry", "り"),
            ("gy", "ぎ"), ("jy", "じ"), ("zy", "じ"), ("dy", "ぢ"), ("by", "び"), ("vy", "ゔ"), ("py", "ぴ"), ("fy", "ふ"),
        ] { small(p, h, y) }
        small("sh", "し", "ゃ _ ゅ ぇ ょ")
        small("ch", "ち", "ゃ _ ゅ ぇ ょ")
        small("j", "じ", "ゃ _ ゅ ぇ ょ")
        small("th", "て", y)
        small("dh", "で", y)
        small("ts", "つ", "ぁ ぃ _ ぇ ぉ")
        small("f", "ふ", "ぁ ぃ _ ぇ ぉ")
        small("v", "ゔ", "ぁ ぃ _ ぇ ぉ")
        small("wh", "う", "ぁ ぃ _ ぇ ぉ")
        for (p, h) in [("kw", "く"), ("gw", "ぐ"), ("sw", "す"), ("tw", "と"), ("dw", "ど"), ("q", "く")] { small(p, h) }
        small("qw", "く", "ゎ ぃ ぅ ぇ ぉ")
        for p in ["l", "x"] {
            m[p + "tu"] = "っ"
            m[p + "tsu"] = "っ"
            m[p + "wa"] = "ゎ"
            m[p + "ka"] = "ヵ"
            m[p + "ke"] = "ヶ"
        }
        m["wyi"] = "ゐ"
        m["wye"] = "ゑ"
        m["nn"] = "ん"
        m["n'"] = "ん"
        m["n’"] = "ん"
        m["zh"] = "←"
        m["zj"] = "↓"
        m["zk"] = "↑"
        m["zl"] = "→"
        for (k, v) in symbols { m[String(k)] = v }
        return m
    }()

    static let symbols: [Character: String] = Dictionary(
        uniqueKeysWithValues: zip(
            ##"-,.[]{}!"#$%&'()*+/:;<=>?@^_`|~\"##, "ー、。「」『』！”＃＄％＆’（）＊＋・：；＜＝＞？＠＾＿｀｜〜￥".map(String.init)
        ))

    /// c は ⌥ と Shift を除いたキーの文字
    static func option(_ c: Character, shift: Bool) -> String? {
        switch (c, shift) {
        case ("[", false): "［"
        case ("[", true): "｛"
        case ("]", false): "］"
        case ("]", true): "｝"
        case ("9", false): "【"
        case ("9", true): "〔"
        case ("0", false): "】"
        case ("0", true): "〕"
        case ("'", false): "‘"
        case ("'", true): "“"
        case ("-", false): "－"
        case (";", false), ("/", true): "…"
        case (";", true): "‥"
        case ("\\", false): "＼"
        // JIS キーボードの Shift+ろ
        case ("_", true): "_"
        default: nil
        }
    }

    static let prefixes: Set<String> = {
        var s = Set<String>()
        for k in map.keys { for i in 1..<max(1, k.count) { s.insert(String(k.prefix(i))) } }
        return s
    }()

    /// きょ → kyo
    static let pairSpelling: [String: String] = {
        var s: [String: String] = [:]
        for (k, v) in map.sorted(by: { ($0.key.count, $0.key) < ($1.key.count, $1.key) })
        where v.count == 2 && s[v] == nil { s[v] = k }
        return s
    }()

    /// し → si（短いローマ字を優先）
    static let spelling: [String: String] = {
        var s: [String: String] = [:]
        for (k, v) in map.sorted(by: { ($0.key.count, $0.key) < ($1.key.count, $1.key) })
        where v.count == 1 && s[v] == nil { s[v] = k }
        s["ん"] = "nn"
        return s
    }()
}
