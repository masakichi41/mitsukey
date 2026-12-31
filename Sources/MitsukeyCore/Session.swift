/// 1つのクライアントの入力状態を管理する状態機械
/// - 未確定文字列（buffer）: 入力のたびに変換し直す末尾の部分
/// - 変換済みの文節（convertedSegments）: 変換し直さないがまだ確定していない部分
/// - 文節の選択（isConverting）: ←→やスペースで文節や候補を選んでいる状態
/// - 文節の編集（opened）: 文節をかなに戻して1文字ずつ直している状態
/// - サジェストウィンドウ（suggestion）: 入力の停止時に出す小さい候補ウィンドウ
public struct Session: Sendable {
    public struct Options: Sendable, Equatable {
        public var fullWidthDigits = false
        public var punctuation = Punctuation.standard
        public var predicts = true
        public var fixesTypos = true
        /// 変換候補の絵文字は変換エンジンが除くため、この設定で除くのは予測の候補だけ
        public var showsEmoji = true
        /// ←→で選んだ文節の直後に続けて入力できる（アプリの初期設定はオン）
        public var editsInPlace = false
        /// 読みが英字の登録語（かなとして読める場合もローマ字のまま変換する）
        private(set) var latinWords: [String] = []
        /// 登録語の読み（listed は候補にだけ出す語）
        private(set) var registered: Set<String> = [], listed: Set<String> = []
        /// 「、」「。」を含む登録語（句読点の設定に関わらず登録どおりに表示する）
        private(set) var literals: Set<Word> = [], longestLiteral = 0
        /// 使用しない登録語（過去に確定した文からの予測でも除外する）
        private(set) var hidden: [Word] = []
        public init() {}

        public mutating func use(_ words: [UserWord], hides: Bool = false) {
            hidden = hides ? words.flatMap(\.forms) : []
            let words = hides ? [] : words
            // 短い英字はかな入力のローマ字と区別できない
            latinWords = words.filter { $0.isLatin && $0.reading.count >= 4 }.map(\.reading)
            registered = Set(words.map(\.reading))
            listed = Set(words.filter { !$0.isLive }.map(\.reading))
            literals = Set(words.filter { $0.surface.contains(where: Punctuation.isMark) }.flatMap(\.forms))
            longestLiteral = literals.map(\.reading.count).max() ?? 0
        }
    }

    /// 変換済みの文節がこの数に達したら先頭から確定する（Apple の日本語入力と同じ）
    public static let settledLimit = 5
    /// 続きの入力で表記が変わってよい末尾のまとまりの数（「確認してください」で1つ）
    public static let movableLimit = 2
    /// 「nn」の別の読み方とのスコア差がこれ以上なら読みを確定する
    static let clearLead = 5.0

    public var options = Options() {
        didSet {
            buffer.fullWidthDigits = options.fullWidthDigits
            if options.registered != oldValue.registered || options.literals != oldValue.literals
                || options.punctuation != oldValue.punctuation || options.showsEmoji != oldValue.showsEmoji
            {
                conversions = [:]
                lists = [:]
                asked = []
                askedLists = []
            }
        }
    }

    // MARK: 未確定文字列

    var convertedSegments: [Segment] = [] {
        // Place の位置は convertedSegments を基準にしているため、
        // convertedSegments が変わったら候補を作り直す
        didSet {
            if case .place = suggestion {
                suggestion = nil
                wantsSuggestion = isPaused
            }
        }
    }
    var buffer = RomajiBuffer()
    /// 変換せずかなのまま編集している（esc の後など）
    var isEditingKana = false
    /// delete でかなに戻した範囲の開始位置（次の入力までかなのまま表示する）
    var kanaFrom: Int?
    var live: Conversion?
    var shown: [Unit] = []
    var judge = DisplayJudge()
    /// ローマ字のまま変換した英語まじりの結果（mixedShown は表示してよいもの）
    var mixed: (keys: String, words: [KeyWord])?
    var mixedShown: (keys: String, words: [KeyWord])?
    /// 英語と判定したが日本語の途中かもしれない結果（入力の停止時か確定時に使う）
    var uncertainEnglish: (keys: String, words: [KeyWord])?
    var askedKeys = "", answeredKeys = ""
    /// 英語まじりの最後の文節をかなに戻したときのローマ字（次の入力までかなとして扱う）
    var kanaKeys = ""
    /// 文字の削除後に英単語かどうかを確認し直しているローマ字
    var recheckedKeys = ""
    var isKanaTail: Bool { isMixedCurrent && kanaKeys == buffer.typed }
    /// かなとしても読める英単語（issue など）の判定
    enum English {
        case none
        /// ローマ字のまま変換して確認中か、英語と判定済み
        case keys
        /// 日本語と判定済み
        case kana
    }
    var english = English.none
    /// 変換を始めたときに入力途中だった子音（変換せず末尾に残す）
    var trailing: Segment?
    enum Suggestion {
        case place(Place, rows: [Choice])
        /// 末尾の1〜2文節をまとめて置き換える候補（入力ミスの訂正と続きの予測）
        /// start は置き換える範囲より前の読みの長さ、before はその表示、shown は範囲内の表示
        case tail(start: Int, before: String, shown: String, rows: [Choice])
        var rows: [Choice] {
            switch self {
            case .place(_, let r), .tail(_, _, _, let r): r
            }
        }
    }
    var suggestion: Suggestion? { didSet { if suggestion?.rows.first?.mark != .corrected { shownFix = nil } } }
    var wantsSuggestion = false
    var shownFix: Typo.Fix?
    /// earlyFix は入力の停止前に届いた訂正（後からの割り込みは誤選択を招くため最初から出す）
    var askedFix = "", earlyFix: (fix: Typo.Fix, keys: String, left: String)?
    public var phrases = Phrases()
    var prediction: (query: Prediction.Query, rows: [Choice])?
    /// 変換結果が届いたら予測を依頼する
    var wantsPrediction = false
    /// 入力の停止中（次の入力まで漢字を表示する基準を緩める）
    var isPaused = false
    /// 入力が止まっても候補を出さない（削除の直後など）
    var isAfterDelete = false

    // MARK: 文の途中の編集（editsInPlace）

    /// 編集箇所より後ろの文節（前の文節は convertedSegments の先頭 editStart 個）
    var segmentsAfterEdit: [Segment] = []
    var editStart = 0
    /// esc で戻す
    var stateBeforeEdit: Snapshot?
    /// 編集中の文節の元の形（編集中の内容は buffer にある）
    var opened: Segment?
    public var isEditing: Bool { !segmentsAfterEdit.isEmpty || opened != nil }
    public var isOpen: Bool { opened != nil }
    /// カーソル前後の読み（検証ツール用）
    public var around: (before: String, after: String) {
        (
            convertedSegments.map(\.reading).joined() + buffer.kana.prefix(buffer.cursor) + buffer.pending,
            buffer.kana.dropFirst(buffer.cursor) + segmentsAfterEdit.map(\.reading).joined()
        )
    }
    /// 文節の編集を終えた場合の表示（入力の停止時に出し、次のキーでかなに戻す）
    var editedPreview: (segments: [Segment], edited: Range<Int>)?
    /// editedPreview を求めるための複製（構造体は自身を直接持てないため配列にする）
    var rehearsal: [Session] = []
    var isRehearsing = false
    /// 変換結果が届いたら選ぶ文節（先頭から char 文字目の読みを含むもの）
    /// cursor があれば文節の編集を始めてカーソルを置く（-1 は文節の先頭から1文字後ろ）
    var pendingSelection: (char: Int, cursor: Int?)?

    // MARK: 文節と候補の選択

    var isConverting = false
    public internal(set) var segments: [Segment] = []
    public internal(set) var focus = 0
    var list: Popup?
    var wantsList = false
    /// スペースで変換を始めた場合に表示が変わらないままになるのを防ぐ
    var wantsChange = false
    /// スペースで置き換えた箇所と元の表記（候補一覧では元の表記を候補の直前に置く）
    var changing: (from: Choice, place: Place)?
    /// ←→で文節を選んだ後など
    /// false の場合は元の位置に入れる（後ろに followingCount 個の文節がある）
    var insertsAfterFocus = false
    var followingCount = 0
    /// 全文再変換（⌃A）で1つにまとめる前の文節
    var segmentsBeforeMerge: [Segment] = []
    /// 変換を始める前の状態（esc で戻す）
    struct Snapshot {
        var convertedSegments: [Segment], buffer: RomajiBuffer, isEditingKana: Bool, kanaFrom: Int?, live: Conversion?,
            shown: [Unit],
            judge: DisplayJudge
        var mixed: (keys: String, words: [KeyWord])?, mixedShown: (keys: String, words: [KeyWord])?, english: English,
            isPaused: Bool
        var askedKeys: String, answeredKeys: String
        var segmentsAfterEdit: [Segment], editStart: Int, opened: Segment?,
            editedPreview: (segments: [Segment], edited: Range<Int>)?
        var isEditing: Bool { !segmentsAfterEdit.isEmpty || opened != nil }
    }
    var stateBeforeConversion: Snapshot?
    /// 末尾の1〜2文節をまとめて置き換えている間の元の文節
    var replacedSegments: [Segment] = []
    /// 訂正の候補を選んだ文節に設定するローマ字（読みとの不一致を防ぐ）
    var fixedKeys: RomajiBuffer?

    // MARK: 変換結果と応答待ち

    struct Asked: Hashable { var reading: String, left: String }
    var conversions: [Asked: Conversion] = [:]
    var lists: [Asked: [Choice]] = [:]
    var asked = Set<Asked>(), askedLists = Set<Asked>()
    enum Wait: Equatable {
        case enter(last: Bool)
        case step(Int)
        case resize([Segment])
        case finish, whole
    }
    var wait: Wait?
    var queued: [Key] = []
    var token = 0, waitToken = 0

    // MARK: 確定済みの文

    var typed = TypedText()
    public var context: String { typed.text }
    /// 文の途中で自動的に確定した文節（学習は文の終わりにまとめて行う）
    var committed: [Segment] = []
    /// 再変換する前の文字列（esc で元に戻す）
    var original: String?
    /// 変換が時間内に届かず表示どおりに進めた回数
    public private(set) var missed = 0
    /// 再変換の対象にあった「、。」（再変換後も元の文字を保つ）
    var originalMarks: [Character] = []
    /// 直前に確定した文節（かなキー2回で再変換するため、コントローラの再生成時も引き継ぐ）
    public var last: [Segment] = []

    public init() {}

    public var isEmpty: Bool {
        convertedSegments.isEmpty && buffer.isEmpty && segmentsAfterEdit.isEmpty && !isConverting
    }
    public var isWaiting: Bool { wait != nil }
    /// 未確定文字列全体の読み（検証ツール用、表記と読みが食い違う文節があれば nil）
    public var reading: String? {
        let s = (isConverting ? segments : convertedSegments).map(\.asTyped)
        guard
            (s + segmentsAfterEdit).allSatisfy({
                $0.isForgotten || $0.keys.isLatin || $0.words.contains(where: \.isSpelled)
                    || $0.words.reading == $0.reading
            })
        else { return nil }
        if let opened {
            // 英単語はつづりのまま編集するため、読みはローマ字から求める
            guard opened.words.contains(where: \.isSpelled) else { return around.before + around.after }
            var keys = RomajiBuffer(typing: buffer.typed, fullWidthDigits: options.fullWidthDigits)
            keys.flush()
            return s.map(\.reading).joined() + (isOpenChanged ? keys.kana : opened.reading)
                + segmentsAfterEdit.map(\.reading).joined()
        }
        return s.map(\.reading).joined()
            + (isConverting ? "" : buffer.kana + buffer.pending + segmentsAfterEdit.map(\.reading).joined())
    }
    mutating func miss() { missed += 1 }

    /// 未確定文字列全体のローマ字（検証ツール用）
    public var typedKeys: String {
        (isConverting ? segments : convertedSegments).map(\.keys.typed).joined()
            + (isConverting ? "" : buffer.typed + segmentsAfterEdit.map(\.keys.typed).joined())
    }
    public mutating func use(_ weights: JudgeWeights) { judge.weights = weights }

    public mutating func forgetContext() {
        typed = TypedText()
        last = []
    }

    /// クライアントから読んだカーソル前の文を文脈にする（入力の開始直後だけ）
    public mutating func setContext(_ line: String) -> [Effect] {
        guard !isConverting, wait == nil, committed.isEmpty, convertedSegments.isEmpty, live == nil, mixed == nil,
            typed.join(options.punctuation.read(line))
        else { return [] }
        return isEditingKana || buffer.isLatin || convertsRomaji || !buffer.pending.isEmpty ? [] : ask(buffer.kana)
    }

    /// コントローラの再生成時に状態を引き継ぐ（別のアプリに移った場合は文の終わりとみなす）
    public mutating func resume(context s: String, last l: [Segment], isElsewhere: Bool) {
        guard isEmpty else { return }
        if last.isEmpty { last = l }
        typed = TypedText(s)
        if isElsewhere { typed.endSentence() }
    }

    public var lastText: String? {
        isEmpty && !last.isEmpty ? options.punctuation.shown(last.map(\.surface).joined()) : nil
    }

    // MARK: キー入力

    public mutating func handle(_ key: Key) -> (consumed: Bool, effects: [Effect]) {
        if wait != nil {
            queued.append(key)
            return (true, [])
        }
        var key = key
        if isEmpty || !options.editsInPlace {
            switch key {
            case .optionBackspace: key = .backspace
            case .optionLeft: key = .left
            case .optionRight: key = .right
            default: break
            }
        }
        if isEmpty { return handleEmpty(key) }
        defer {
            if !isEditing, !isConverting, wait == nil {
                editStart = 0
                stateBeforeEdit = nil
            }
        }
        var effects: [Effect] = []
        if isConverting {
            effects = handleConverting(key)
        } else if case .char = key {
            effects = handleComposing(key)
        } else {
            effects = remembering { $0.handleComposing(key) }
        }
        // 編集中の文節も入力の停止時に変換結果を表示する
        if isOpenChanged, editedPreview == nil, wait == nil {
            token += 1
            effects.append(.timer(.lull, token: token))
        }
        return (true, effects)
    }

    mutating func remembering(_ operate: (inout Session) -> [Effect]) -> [Effect] {
        let before = Snapshot(
            convertedSegments: convertedSegments, buffer: buffer, isEditingKana: isEditingKana, kanaFrom: kanaFrom,
            live: live, shown: shown, judge: judge,
            mixed: mixed, mixedShown: mixedShown, english: english, isPaused: isPaused, askedKeys: askedKeys,
            answeredKeys: answeredKeys, segmentsAfterEdit: segmentsAfterEdit, editStart: editStart, opened: opened,
            editedPreview: editedPreview)
        let done = committed.count
        let effects = operate(&self)
        if opened != nil, !before.isEditing, committed.count == done { stateBeforeEdit = before }
        if isConverting || wait != nil, committed.count == done { stateBeforeConversion = before }
        return effects
    }

    mutating func handleEmpty(_ key: Key) -> (Bool, [Effect]) {
        switch key {
        case .char(let c): return (true, type(c))
        case .option(let c, let shift):
            guard let s = RomajiTable.option(c, shift: shift) else { return (false, []) }
            return (true, literal(s, c))
        case .keypad(let c): return insertNow(String(c))
        case .space, .optionSpace: return insertNow("\u{3000}")
        case .shiftSpace: return insertNow(" ")
        // アプリに渡すキーのうち文脈が変わるもの
        case .enter: typed.endSentence()
        case .backspace: typed.deleteLast()
        default: break
        }
        return (false, [])
    }

    mutating func insertNow(_ s: String) -> (Bool, [Effect]) {
        typed.append(s)
        return (true, [.insert(s)])
    }

    mutating func handleComposing(_ key: Key) -> [Effect] {
        let isPlain = !isEditingKana && !buffer.isLatin
        wantsChange = false
        if opened != nil, let effects = handleOpened(key) { return effects }
        switch key {
        case .optionLeft, .optionRight:
            if isPlain { return openNear(key == .optionLeft) }
            buffer.moveCursor(by: key == .optionLeft ? -1 : 1)
            return []
        case .whole: return startWholeReconversion()
        case .char(let c): return type(c)
        case .option(let c, let shift): return RomajiTable.option(c, shift: shift).map { literal($0, c) } ?? []
        case .keypad(let c): return literal(String(c), c)
        case .optionSpace: return literal("\u{3000}", " ")
        case .space where buffer.isLatin: return type(" ")
        case .tab where suggestion == nil && isPlain: return []
        case .space, .down, .tab:
            wantsChange = true
            return suggestion == nil ? enter(last: false) : takeSuggestion()
        case .shiftSpace, .pageUp, .pageDown: return enter(last: false)
        case .up: return []
        case .shiftTab: return suggestion == nil ? enter(last: false) : []
        case .left, .shiftLeft:
            if isPlain { return walk(-1) }
            buffer.moveCursor(by: -1)
            return []
        case .right, .shiftRight:
            // 文末では先頭の文節を選ぶ
            if isPlain { return walk(1) }
            buffer.moveCursor(by: 1)
            return []
        case .home:
            if !isPlain { buffer.moveCursorToStart() }
            return []
        case .end:
            if !isPlain { buffer.moveCursorToEnd() }
            return []
        case .enter: return isEditing ? returnToEnd() : commitVisible()
        case .escape where isEditing:
            return stateBeforeEdit.map { restore($0) } ?? revertAll(visibleSegments() + segmentsAfterEdit)
        case .escape:
            // esc は最後の文節、全体の順にかなに戻し、全体がかなになったら消す
            // 「今日はGitHub」のように最後の文節で表示が変わらない場合は全体まで進める
            let shown = composed.text
            if !isEditingKana {
                let effects = revertTail()
                if convertedSegments.isEmpty || composed.text != shown { return effects }
            }
            if !convertedSegments.isEmpty { return revertAll(convertedSegments + [Segment(keys: buffer, words: [])]) }
            let before = original
            return clear() + (before.map { [.insert(options.punctuation.shown($0))] } ?? [])
        case .backspace: return deleteBackward()
        case .optionBackspace: return deleteClause()
        case .delete: return clear()
        case .script(let s): return transliterate(s)
        case .shiftTap:
            guard buffer.isLatin else { return [] }
            freezeRun()
            return []
        }
    }

    // MARK: タイマー

    public mutating func fired(_ timer: Timer, token: Int) -> [Effect] {
        switch timer {
        case .lull:
            guard token == self.token else { return [] }
            // 文の途中では続きがすでにあるため予測しない
            wantsPrediction = options.predicts && !isAfterDelete && segmentsAfterEdit.isEmpty
            // 読みモデルを順番に使うため、訂正を先に依頼する（入力ミスの場合は予測が役に立たない）
            return askFix() + askPrediction() + [.timer(.pause, token: token)]
        case .pause where isOpen:
            // 子音の入力途中はカーソルを残す
            guard token == self.token, isOpenChanged, editedPreview == nil, wait == nil,
                buffer.pending.isEmpty || buffer.pending == "n"
            else { return [] }
            var s = self
            s.isRehearsing = true
            rehearsal = [s]
            return rehearse { _ in [] }
        case .pause:
            guard token == self.token, !isConverting, !isEditingKana, kanaFrom == nil, !buffer.isLatin, !isPaused else {
                return []
            }
            isPaused = true
            takeHeld()
            let fix = askFix()
            if convertsRomaji || isMixedCurrent {
                if let m = mixed, m.keys == buffer.typed, buffer.pending.isEmpty { mixedShown = m }
                suggestKeys()
                return (takeEarlyFix() ?? []) + fix
            }
            // 文節を削除した直後は削除前の変換が残っているため、現在の読みで選び直す
            if let l = live, l.candidates.first?.reading != l.reading {
                live = nil
                guard let c = conversion(buffer.kana) else { return ask(buffer.kana) }
                return apply(c)
            }
            // 削除の直後は編集中とみなして表示を変えない（Apple の日本語入力と同じ）
            if !isAfterDelete { relax() }
            wantsSuggestion = !isAfterDelete
            return suggest() + fix
        case .wait:
            guard token == waitToken, wait != nil else { return [] }
            miss()
            return giveUp()
        }
    }

    // MARK: 文節の結合

    func join(_ s: [Segment]) -> Segment {
        var keys = s[0].keys
        for x in s.dropFirst() { keys.append(x.keys) }
        return Segment(keys: keys, words: s.flatMap(\.words))
    }
}

extension Candidate {
    /// 語の途中で切れる場合は nil
    func removingFirst(_ n: Int) -> Candidate? {
        var at = 0
        var rest = words[...]
        while at < n, let w = rest.first {
            at += w.reading.count
            rest = rest.dropFirst()
        }
        return at == n && !rest.isEmpty ? Candidate(words: Array(rest), score: score) : nil
    }

    func prefix(_ n: Int) -> Candidate {
        var at = 0
        return Candidate(
            words: Array(
                words.prefix {
                    at += $0.reading.count
                    return at <= n
                }), score: score)
    }
}

extension ReadingStats {
    func removingFirst(_ n: Int) -> ReadingStats {
        ReadingStats(next: Array(next.dropFirst(n)), logp: Array(logp.dropFirst(n)))
    }
}
