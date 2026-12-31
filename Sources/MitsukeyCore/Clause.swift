/// Apple の日本語入力に合わせて文節に分ける
/// 一般的な文節より細かい: 会議の|資料を|確認|して|ください
public enum ClauseSplitter {
    /// 直前の語につなげる助詞や助動詞
    private static let particles = Set(
        """
        は が を に で と も へ の や か ね よ な だ た て ん う ば ず ぬ ぞ ぜ れば
        です ます まし ませ ました ません ましょ ましょう でし でした でしょ でしょう だっ だった だろ だろう ござい ございます じゃ じゃん なら なり
        から まで より ので のに けど けれど けれども とか って だけ しか ほど くらい ぐらい など たり ながら つつ たら ても でも のみ こそ さえ すら やら ばかり ずつ ごと かしら っけ
        たい たく たかっ れる られ られる せる べき ちゃ ちゃう ちゃっ てる てた である であり であれ よう ような ように ようと
        すぎ すぎる すぎて やすい やすく やすかっ やすさ にくい にくく にくかっ づらい っぽい っぽく っぷり きれ きれる きれず らしい らしく みたい みたいな みたいに
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// particles の組み合わせに見えるが、自立する語
    private static let independentWords: Set<String> = ["もの", "はず", "もう", "なに", "なん", "なか", "もと", "やや", "とも", "よって"]
    /// 名詞や助詞の後では区切り、「高いし」では区切らない
    private static let suru: Set<String> = [
        "し", "さ", "せ", "する", "した", "して", "しよ", "しよう", "しない", "すれ", "すれば", "しろ", "され", "される", "させ", "させる", "せず",
    ]
    /// 「ご利用|ください」は区切り、「読みください」は区切らない
    private static let polite: Set<String> = ["ください", "くださ", "いただき", "いただい", "いただく", "いただけ", "なさい", "なさっ"]
    private static let negations: Set<String> = ["ない", "なく", "なかっ", "なけれ", "なし", "なさ", "なさそう"]
    private static let prefixes = Set(
        "お ご 御 新 再 非 未 各 全 第 約 旧 元 副 超 最 高 低 大 小 多 無 不 他 同 当 毎".split(separator: " ").map(String.init))

    public static func split(_ words: [Word]) -> [[Word]] {
        var out: [[Word]] = []
        let all = cut(words)
        for (i, w) in all.enumerated() {
            if let p = out.last?.last, !isBoundary(p, w), !startsSigns(all, i) {
                out[out.count - 1].append(w)
            } else {
                out.append([w])
            }
        }
        return out
    }

    /// 「了解・・・」の「・・・」をまとめて「…」に変換できるよう、連続する記号を1文節にする
    private static func startsSigns(_ all: [Word], _ i: Int) -> Bool {
        func isSign(_ w: Word) -> Bool { w.surface.allSatisfy(\.isSign) }
        guard isSign(all[i]), i == 0 || !isSign(all[i - 1]) else { return false }
        return all[i].surface.count > 1 || i + 1 < all.count && isSign(all[i + 1])
    }

    /// 文節の境界が語の途中に来ないように分割する（冪等）
    static func cut(_ words: [Word]) -> [Word] { words.flatMap(parts) }

    /// 変換エンジンが1語で返す「という」「仕入れに行き」などを、助詞の後で分割する
    private static func parts(_ w: Word) -> [Word] {
        guard !w.reading.isEmpty else { return [] }
        func cut(_ s: String.Index, _ r: String.Index) -> [Word] {
            parts(Word(String(w.surface[..<s]), String(w.reading[..<r])))
                + parts(Word(String(w.surface[s...]), String(w.reading[r...])))
        }
        if w.surface.isAllHiragana {
            // ユーザ辞書の語などは、読みと表記が異なることがある
            guard w.reading == w.surface, !isAttached(w.surface), !Self.independentWords.contains(w.surface) else {
                return [w]
            }
            for p in ["では", "でも", "に", "と", "を", "て", "が", "は"]
            where w.surface.hasPrefix(p) && w.surface.count > p.count {
                let rest = String(w.surface.dropFirst(p.count))
                if verbs.contains(rest) || negations.contains(rest) || p == "を" && suru.contains(rest) {
                    return cut(
                        w.surface.index(w.surface.startIndex, offsetBy: p.count),
                        w.reading.index(w.reading.startIndex, offsetBy: p.count))
                }
            }
            return [w]
        }
        for p in "をにのがはでと" {
            // 助詞が複数ある場合は、表記と読みの対応が決まらないため分割しない
            guard let s = w.surface.firstIndex(of: p), let r = w.reading.firstIndex(of: p),
                s == w.surface.lastIndex(of: p), r == w.reading.lastIndex(of: p)
            else { continue }
            let (ns, nr) = (w.surface.index(after: s), w.reading.index(after: r))
            if ns < w.surface.endIndex, nr < w.reading.endIndex, !w.surface[ns].isHiragana || p == "を" {
                return cut(ns, nr)
            }
        }
        return [w]
    }

    /// 変換エンジンが助詞とまとめて1語で返すことのある動詞
    private static let verbs: Set<String> = [
        "いう", "いっ", "いった", "いえ", "つい", "ついて", "よっ", "よって", "よる", "とっ", "とって", "たいし", "おけ", "おける", "おい", "おいて", "なる",
        "なっ", "なり", "ある", "あり", "ありません", "ともに", "き", "いき", "いく", "おく", "おき", "しまう", "しまい", "しまっ", "まとめて",
    ]

    /// 「とかを」「なのか」のように、particles の組み合わせだけでできているか
    static func isAttached(_ s: String) -> Bool {
        if independentWords.contains(s) { return false }
        let c = Array(s)
        var reach = [true] + Array(repeating: false, count: c.count)
        for i in 0..<c.count where reach[i] {
            for n in 1...min(6, c.count - i) where particles.contains(String(c[i..<(i + n)])) { reach[i + n] = true }
        }
        return reach[c.count]
    }

    /// 助詞などで終わる大きな区切り（「確認|して|ください」の途中は含まない）
    static func isPhraseBoundary(_ p: Word, _ n: Word) -> Bool {
        guard let last = p.surface.last, last.isHiragana || last.isBreakPunctuation else { return false }
        return !n.surface.isAllHiragana || "をがはにのもとでへ".contains(last) || Punctuation.isMark(last)
    }

    private static func isBoundary(_ p: Word, _ n: Word) -> Bool {
        guard let last = p.surface.last, let head = n.surface.first else { return false }
        if head.isBreakPunctuation { return head == "「" }
        if last.isBreakPunctuation { return last != "「" && !(last == "」" && isAttached(n.surface)) }
        if prefixes.contains(p.surface) || ["その後", "その他"].contains(p.surface + n.surface) { return false }
        // 変換エンジンは「クロード」を「ク・ロー・ド」に分けることがあるため、短いカタカナはつなぐ
        if last.isKatakanaLike, head.isKatakanaLike, p.surface.count < 3 || n.surface.count < 3 { return false }
        guard n.surface.isAllHiragana else {
            // 連続する名詞も区切るが、「3冊」「設立後」「GitHub Actions」は区切らない
            return last.isHiragana
                || !(p.surface.isNumeral || n.surface.count == 1 || n.surface.hasPrefix("付")
                    || last.isASCII && head.isASCII)
        }
        let isParticle = isAttached(p.surface)
        let isTe = ["て", "で"].contains(last) && isParticle
        let isNoun = !last.isHiragana || !p.surface.isAllHiragana && "おご".contains(p.surface.first!)
        if suru.contains(n.surface) { return isNoun || isParticle && !["た", "だ", "る", "ない"].contains(p.surface) }
        if polite.contains(n.surface) { return isNoun || isTe }
        if negations.contains(n.surface) { return isParticle && "はがもにのと".contains(last) }
        if ["いる", "い"].contains(n.surface) { return isParticle && !isTe && n.surface == "いる" }
        // 1文字の語は活用語尾とみなす（「て」の後の「き」「み」「こ」は動詞）
        if n.surface.count == 1 {
            return ["お", "ご"].contains(n.surface) || isTe && ["き", "み", "こ"].contains(n.surface)
        }
        return !isAttached(n.surface)
    }
}

extension String {
    fileprivate var isNumeral: Bool { allSatisfy { $0.isNumber || "〇一二三四五六七八九十百千万億兆数何".contains($0) } }
}

extension [[Word]] {
    /// 各文節が終わる位置（読みの文字数）
    var readingEnds: [Int] {
        var at = 0
        return map { clause in
            at += clause.reading.count
            return at
        }
    }

    /// 各文節が始まる位置（読みの文字数）
    var readingStarts: [Int] { [0] + readingEnds.dropLast() }
}
