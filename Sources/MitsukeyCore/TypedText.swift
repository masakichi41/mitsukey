/// 変換の文脈に使う直前の入力（文体も手がかりになるため、話題が変わっても残す）
public struct TypedText: Sendable, Equatable {
    /// これより長くしても変換精度は上がらない
    static let limit = 40
    /// カーソル前の文がこの文字数以上あれば、入力した文は使わない
    static let enough = 20

    public private(set) var text = ""
    /// 文が終わった後、まだ何も入力していない
    private var isEnded = false

    init(_ s: String = "") { text = String(s.suffix(Self.limit)) }

    mutating func append(_ s: String) {
        // 改行を含む登録語では、前の段落を文脈に使わない
        text = s.lastIndex(where: \.isNewline).map { String(s[s.index(after: $0)...]) } ?? text + s
        isEnded = false
    }

    /// 文脈が変わり、表示と異なる表記で確定することがあるため、入力の途中では呼ばない
    mutating func trim() { text = String(text.suffix(Self.limit)) }

    /// 区切りがあると、次の文が続きではないと判断でき、変換精度が上がる
    mutating func endSentence() {
        if let c = text.last, !"。！？!?…".contains(c) { append("。") }
        isEnded = true
    }

    /// 端末では送信済みの行を削除できないため、文が終わった後の delete は無視する
    mutating func deleteLast() { if !isEnded { text = String(text.dropLast()) } }

    /// line はカーソル前の文（段落の先頭や、文を読めないアプリでは空）
    mutating func join(_ line: String) -> Bool {
        guard !text.hasSuffix(line) else { return false }
        if line.count >= Self.enough {
            text = ""
        } else if let same = (0...min(text.count, line.count)).last(where: { $0 > 1 && text.hasSuffix(line.prefix($0)) }
        ) {
            // 入力した文の後に英字などが追加されている場合は、重複部分をまとめる
            text.removeLast(same)
        } else {
            endSentence()
        }
        append(line)
        trim()
        return true
    }
}
