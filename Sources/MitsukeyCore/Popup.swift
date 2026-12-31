/// 候補ウィンドウ
public struct Popup: Sendable, Equatable {
    public var rows: [Choice]
    public var selected: Int?
    /// 番号付きの9行の一覧（false の場合は5行）
    public var isFull = false
    /// 最初のスペースで選ぶ行（上には半角英字などが隠れていて、↑で戻ると表示される）
    var first = 0
    /// サジェストウィンドウの行だけを持つ（最後まで進むと残りの候補を追加する）
    var isSuggestion = false
    /// 表示範囲の先頭の行
    public var top = 0
    /// ウィンドウを揃える位置（未確定文字列の先頭からの UTF-16 単位）
    public var offset: Int

    public init(rows: [Choice], selected: Int?, first: Int = 0, offset: Int) {
        self.rows = rows
        self.selected = selected
        self.first = first
        self.offset = offset
        top = first
    }

    public var visibleRows: Int { isFull ? 9 : 5 }
    /// ウィンドウの高さに使う行数（候補が少ない場合は空行を出さない）
    public var drawnRows: Int { max(1, min(visibleRows, rows.count - top)) }
    /// 記録と試験用（* は選択中の行、ⓘ は訂正の候補）
    public var visibleTexts: [String] {
        rows.indices.dropFirst(top).prefix(visibleRows).map {
            ($0 == selected ? "*" : "") + rows[$0].text + (rows[$0].mark == .corrected ? "ⓘ" : "")
        }
    }

    /// 上へ戻るときは選んだ行の上に1行残す（Apple の日本語入力と同じ）
    mutating func select(_ i: Int) {
        top = i < selected ?? i ? min(top, max(0, i - 1)) : max(top, i - visibleRows + 1)
        selected = i
    }
}
