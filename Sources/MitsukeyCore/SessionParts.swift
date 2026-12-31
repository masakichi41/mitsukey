public enum Key: Sendable, Equatable {
    case char(Character)
    /// ⌥と Shift を除いた文字
    case option(Character, shift: Bool)
    case keypad(Character)
    case space, shiftSpace, optionSpace
    case enter, tab, shiftTab, escape, backspace, delete
    /// editsInPlace の場合は文節を削除する（それ以外は backspace と同じ）
    case optionBackspace
    /// editsInPlace の場合は1文字ずつ移動する（それ以外は←→と同じ）
    case optionLeft, optionRight
    /// ⌃A（全文再変換）
    case whole
    case left, right, up, down, shiftLeft, shiftRight, pageUp, pageDown, home, end
    case script(Script)
    /// Shift の単独押し
    case shiftTap
}

/// 状態の更新に伴って呼び出し側が実行する処理
public enum Effect: Sendable, Equatable {
    case insert(String)
    /// 直前に確定した文字列を削除し、未確定文字列として表示し直す
    case takeBack(String)
    /// isAhead は表示前の読みの先行変換
    /// others は同じローマ字の別の読み（sonna の「そんあ」と「そんな」で、有力なほうの結果が返る）
    case convert(reading: String, left: String, isAhead: Bool, others: [String] = [])
    /// 英語まじりのローマ字の変換（others は別の読み方のローマ字で、sonna なら sonnna）
    case convertKeys(keys: String, left: String, others: [String] = [])
    /// 1つの読みの候補一覧
    case list(reading: String, left: String)
    /// 入力ミスを訂正した読みの検索
    case correct(keys: String, left: String)
    case predict(Prediction.Query)
    /// どの語を学習するかは受け取った側が決める
    case learn([Learned])
    /// 経過後に fired(_:token:) を呼ぶ
    case timer(Timer, token: Int)
}

public enum Timer: Sendable, Equatable {
    /// 入力が止まりかけた時点（候補の表示に間に合うよう訂正と予測を依頼する）
    case lull
    /// 入力の停止（かなで表示していた漢字と候補を表示する）
    case pause
    /// 変換待ちの上限
    case wait

    /// 停止の判定は lull と pause の合計（候補が届くまでの時間を見込んで短めにする）
    public var milliseconds: Int {
        switch self {
        case .lull: 200
        case .pause: 60
        case .wait: 300
        }
    }
}

public struct Learned: Sendable, Equatable, Codable {
    public var surface: String, reading: String
    public var isChosen: Bool
    /// 変換前のかなや F7 などで文字種を変えた語は false（学習しない）
    public var isConverted = true
    public init(_ surface: String, _ reading: String, isChosen: Bool, isConverted: Bool = true) {
        self.surface = surface
        self.reading = reading
        self.isChosen = isChosen
        self.isConverted = isConverted
    }
}

public struct Preedit: Sendable, Equatable {
    public struct Part: Sendable, Equatable {
        public var text: String
        public var isFocused: Bool
    }
    public var parts: [Part] = []
    /// UTF-16 単位（文節の選択中はその文節全体）
    public var selection = 0..<0
    public init() {}
    init(parts: [Part], selection: Range<Int>) {
        self.parts = parts
        self.selection = selection
    }
    public var text: String { parts.map(\.text).joined() }
    /// 選択中の文節か編集箇所（UTF-16 単位）
    public var focused: Range<Int>? {
        guard let i = parts.firstIndex(where: \.isFocused) else { return nil }
        let from = parts[..<i].reduce(0) { $0 + $1.text.utf16.count }
        return from..<(from + parts[i].text.utf16.count)
    }
}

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
    var isDecided: Bool { isChosen || isKept || isUnresolved || keys.isLatin || words.contains(where: \.isSpelled) }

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
