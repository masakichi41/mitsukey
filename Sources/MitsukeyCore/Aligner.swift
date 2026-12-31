/// 連続する漢字またはカタカナと、対応する読みの範囲
struct Unit: Sendable, Hashable {
    var start: Int, end: Int, surface: String
}

enum Aligner {
    /// 食べました/たべました → (0, 1, 食)
    static func units(_ surface: String, _ reading: String, offset: Int = 0) -> [Unit] {
        if surface == reading { return [] }
        let s = Array(surface)
        let r = Array(reading)
        guard let raw = walk(s, 0, r, 0) else { return [Unit(start: offset, end: offset + r.count, surface: surface)] }
        var out: [Unit] = []
        for u in raw {
            if let l = out.last, l.end == u.start + offset, l.surface.last!.isKatakanaLike,
                u.surface.first!.isKatakanaLike
            {
                out[out.count - 1].end = u.end + offset
                out[out.count - 1].surface += u.surface
            } else {
                out.append(Unit(start: u.start + offset, end: u.end + offset, surface: u.surface))
            }
        }
        return out
    }

    private static func isLiteral(_ c: Character) -> Bool {
        c.isHiraganaLetter || "ー・".contains(c) || c.isBreakPunctuation || c.isKatakanaLetter
    }

    private static func walk(_ s: [Character], _ i: Int, _ r: [Character], _ j: Int) -> [Unit]? {
        if i == s.count { return j == r.count ? [] : nil }
        let c = s[i]
        if isLiteral(c) {
            guard j < r.count, c.hiragana == r[j], let rest = walk(s, i + 1, r, j + 1) else { return nil }
            // 「コーヒー」の「ー」を前のカタカナにつなげる
            let joins = c.isKatakanaLike && (c != r[j] || (i > 0 && s[i - 1].isKatakanaLetter))
            return joins ? [Unit(start: j, end: j + 1, surface: String(c))] + rest : rest
        }
        var k = i
        while k < s.count, !isLiteral(s[k]) { k += 1 }
        let from = k == s.count ? r.count : j + 1
        guard from <= r.count else { return nil }
        for q in from...r.count {
            if let rest = walk(s, k, r, q) { return [Unit(start: j, end: q, surface: String(s[i..<k]))] + rest }
        }
        return nil
    }
}

extension Character {
    fileprivate var v: UInt32 { unicodeScalars.first!.value }
    var isHiraganaLetter: Bool { (0x3041...0x3096).contains(v) }
    var isKatakanaLetter: Bool { (0x30A1...0x30F6).contains(v) }
    var isKatakanaLike: Bool { isKatakanaLetter || self == "ー" }
    var hiragana: Character { isKatakanaLetter ? Character(Unicode.Scalar(v - 0x60)!) : self }
}
