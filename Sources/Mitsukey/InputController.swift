import AppKit
import InputMethodKit
import MitsukeyCore
import MitsukeyLink
import os

enum Shared {
    private static let health = HealthLog()
    static let tally = TallyLog()
    static let engine = EngineClient(onHealthEvent: { health.add($0, $1) }, tally: tally)
    /// 変換エンジンの起動前と停止中は、遅延として数えない
    static func late() { if engine.isReady { health.add(.late, Settings.engine) } }
    static let phrases = PhraseStore()
    static let words = UserDictionary()
    static let panel = CandidatePanel()
    static let marker = ClauseMarker()
    static let keys = KeysPanel()
    // 入力ソースの切り替えで InputController が再生成されるため、引き継ぐ値をここに置く
    /// 直前に確定した文
    static var last: [Segment] = []
    static var context = (app: "", text: "")
    /// 直前にかなキーを押した時刻（システム起動からの秒数）
    static var lastKana = 0.0

    /// テストの入力が混ざらないよう、入力ソースとして動作するときだけ呼ぶ
    static func openPhrases() {
        phrases.open(LearningFiles.folder.appending(path: LearningFiles.phrases[0]))
    }

    static func flush() {
        phrases.flush()
        tally.flush()
    }

    /// 入力ソースとして動作するときだけ呼ぶ
    static func openWords() {
        words.onStatusChange = { UserDefaults.standard.set($0.rawValue, forKey: DictionaryStatus.key) }
        words.onUpdate = {
            Logger(subsystem: "dev.masakichi41.inputmethod.Mitsukey", category: "words").notice(
                "ユーザ辞書を読みました \(words.words.count)語")
            InputController.reload()
        }
        words.open()
    }
}

/// キー入力の処理ではかなの表示までを同期で行い、変換は待たない
@objc(MitsukeyInputController)
final class InputController: IMKInputController {
    /// Apple 日本語入力の判定に合わせた秒数
    private static let doubleTapInterval = 0.35
    private static let none = NSRange(location: NSNotFound, length: 0)
    /// 候補ウィンドウは共有のため、ほかのクライアントに遅れて届いた応答では更新しない
    private static weak var active: InputController?
    static var isComposing: Bool { active?.session.isEmpty == false }
    static func commitActive() { if isComposing { active?.commitComposition(nil) } }

    private let composer = Composer(engine: Shared.engine, phrases: Shared.phrases)
    private var session: Session { composer.session }
    /// クライアントの bundle identifier
    private var app = ""
    private static let settings = (Bundle.main.bundleIdentifier ?? "") + ".Settings"
    private var rendered = Preedit()
    /// 先頭の文節を確定する前の先頭の位置と、確定した文字の桁数
    private var widthSample: (start: NSRect, cells: CGFloat)?
    private var reconversionRange = none
    /// 未確定文字列をアプリが本文に取り込み済みのため、確定時に挿入しない
    private var isCommittedByClient = false
    private var hasReportedMarkedRange = false
    private var isShiftAlone = false

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        super.init(server: server, delegate: delegate, client: inputClient)
        composer.insert = { [weak self] in self?.insert($0) }
        composer.late = Shared.late
        composer.update = { [weak self] in self?.render() }
        // 設定アプリでの検索語は学習しない（削除するために検索した語の再学習を防ぐ）
        let learn = composer.learn
        composer.learn = { [weak self] in if self?.app != Self.settings { learn($0, $1) } }
    }

    /// 画面なしの再生（Replay.swift）で使う差し替え先
    private var popupLog: ((Popup?) -> Void)?
    private var replayClient: (any IMKTextInput & NSObjectProtocol)?
    override func client() -> (any IMKTextInput & NSObjectProtocol)! { replayClient ?? super.client() }

    func prepareForReplay(_ client: any IMKTextInput & NSObjectProtocol, _ log: @escaping (String) -> Void) {
        replayClient = client
        var last = ""
        popupLog = { p in
            let now =
                p.map { p in "\(p.isFull ? "一覧" : "小窓") +\(p.offset) " + p.visibleTexts.joined(separator: " ") }
                ?? "閉じた"
            if now != last, !(last.isEmpty && p == nil) { log(now) }
            last = now
        }
        composer.configure(options: Settings.options, weights: Settings.engine.weights)
    }

    // MARK: キー入力

    override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask([.keyDown, .flagsChanged]).rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, let client = sender as? any IMKTextInput else { return false }
        if event.type == .flagsChanged { return handleFlags(event) }
        guard event.type == .keyDown else { return false }
        isShiftAlone = false
        if event.keyCode == KeyCode.kana {
            handleKana(event)
            return true
        }
        if isReconvertShortcut(event) {
            reconvert()
            return true
        }
        guard let key = Key(KeyPress(event), bindings: Settings.bindings, editsInPlace: session.options.editsInPlace)
        else {
            // 割り当てのない ⌃ キーや F1〜F5 は、入力中は無視する（Apple 日本語入力と同じ）
            // ターミナルで ⌃C を押したときに、未確定文字列が入力されるのを防ぐ
            if !event.modifierFlags.contains(.command), !session.isEmpty { return true }
            if !session.isEmpty { composer.apply { $0.commitVisible() } }
            return false
        }
        let startsText = session.isEmpty
        let consumed = composer.handle(key)
        if !consumed { share() }
        if startsText, !session.isEmpty { readContext(client) }
        return consumed
    }

    private func handleFlags(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.shift, .control, .option, .command])
        if [KeyCode.leftShift, KeyCode.rightShift].contains(event.keyCode) {
            if flags == .shift {
                isShiftAlone = true
                return false
            }
            if flags.isEmpty, isShiftAlone { _ = composer.handle(.shiftTap) }
        }
        isShiftAlone = false
        return false
    }

    /// 英数キーの場合はシステムが commitComposition を呼ぶため、ここには届かない
    private func handleKana(_ event: NSEvent) {
        // ABC から戻るときのかなキーも切り替え後に届くため、1回目として数える
        guard session.isEmpty, !event.isARepeat else { return }
        // ⌘ をかなキーに割り当てるアプリのイベントは、timestamp が 0 の場合がある
        let time = event.timestamp > 0 ? event.timestamp : ProcessInfo.processInfo.systemUptime
        let isDouble = time - Shared.lastKana < Self.doubleTapInterval
        Shared.lastKana = isDouble ? 0 : time
        if isDouble { reconvert() }
    }

    /// 設定したキーに加えて ⌥⇧R と ⌃delete でも再変換する（別の操作に割り当て済みの場合を除く）
    private func isReconvertShortcut(_ e: NSEvent) -> Bool {
        if let a = Settings.bindings.action(for: KeyPress(e)) { return a == .reconvert }
        let m = e.modifierFlags.intersection([.shift, .control, .option, .command])
        return e.keyCode == KeyCode.r && m == [.option, .shift]
            || e.keyCode == KeyCode.delete && m == .control && session.isEmpty
    }

    // MARK: 表示

    private func insert(_ text: String) {
        guard !isCommittedByClient else {
            rendered = Preedit()
            return
        }
        // 先頭の文節の自動確定で未確定文字列の先頭が右へ動く距離から、文字幅を求める
        if let client = client(), !session.isEmpty, startWithoutPositions(client) != nil {
            widthSample = (start(client), CGFloat(CellLayout.cells(text)))
        }
        client()?.insertText(text, replacementRange: reconversionRange)
        reconversionRange = Self.none
        rendered = Preedit()
    }

    private func share() {
        if !session.last.isEmpty { Shared.last = session.last }
        Shared.context = (app, session.context)
    }

    private func render() {
        share()
        guard let client = client() else { return }
        let preedit = session.preedit
        if preedit != rendered {
            let text = NSMutableAttributedString()
            for (i, p) in preedit.parts.enumerated() {
                text.append(
                    NSAttributedString(
                        string: p.text,
                        attributes: [
                            .underlineStyle: (p.isFocused ? NSUnderlineStyle.thick : .single).rawValue,
                            .markedClauseSegment: i,
                        ]))
            }
            let isFirst = rendered.text.isEmpty
            client.setMarkedText(text, selectionRange: NSRange(preedit.selection), replacementRange: reconversionRange)
            if isFirst {
                hasReportedMarkedRange = false
                // 問い合わせはアプリの応答を待つため、キー入力の処理後に行う
                DispatchQueue.main.async { [weak self] in
                    if let self, !self.rendered.text.isEmpty {
                        self.hasReportedMarkedRange = client.markedRange().location != NSNotFound
                    }
                }
            }
            reconversionRange = Self.none
            rendered = preedit
            if let (before, cells) = widthSample {
                widthSample = nil
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.rendered == preedit else { return }
                    CellWidth.learn(self.app, from: before, to: self.start(client), cells: cells)
                }
            }
        }
        if let popupLog { return popupLog(session.popup) }
        guard Self.active === self else { return }
        mark(preedit, client)
        guard let popup = session.popup else { return Shared.panel.hide() }
        // 座標の問い合わせはアプリの応答を待つため、キー入力の処理後に行う
        DispatchQueue.main.async { [weak self] in
            guard let self, Self.active === self, self.session.popup == popup else { return }
            let line = self.lineRect(at: popup.offset, client)
            Shared.panel.show(popup, line: line, level: Int(client.windowLevel())) { [weak self] i in
                self?.composer.apply { $0.choose(i) }
            }
        }
    }

    /// アプリが選択中の文節を区別して表示する場合と、文字幅が不明な場合は表示しない
    private func mark(_ preedit: Preedit, _ client: any IMKTextInput) {
        let focused = preedit.parts.count > 1 ? preedit.focused : nil
        let caret =
            preedit.selection.isEmpty
                && (preedit.focused != nil || preedit.selection.lowerBound < preedit.text.utf16.count)
            ? preedit.selection : nil
        guard Settings.isOn(.marksClause), focused != nil || caret != nil else { return Shared.marker.hide() }
        DispatchQueue.main.async { [weak self] in
            guard let self, Self.active === self, self.rendered == preedit else { return }
            guard let start = self.startWithoutPositions(client), let cell = CellWidth.known(self.app, start.height)
            else {
                return Shared.marker.hide()
            }
            func rect(_ r: Range<Int>) -> NSRect {
                CellWidth.rect(of: r, in: preedit.text, start: start, cell: cell, app: self.app)
            }
            // 右端に収まらず省略された文節は幅が 0 になる
            let clause = focused.map(rect).flatMap { $0.width > 0 ? $0 : nil }
            let line = caret.map(rect)
            guard clause != nil || line != nil else { return Shared.marker.hide() }
            Shared.marker.show(clause, caret: line, level: Int(client.windowLevel()))
        }
    }

    private func start(_ client: any IMKTextInput) -> NSRect {
        var line = NSRect.zero
        _ = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &line)
        return line
    }

    /// どの位置を問い合わせても先頭の位置を返すアプリ（Ghostty など）の場合だけ、その位置を返す
    private func startWithoutPositions(_ client: any IMKTextInput) -> NSRect? {
        let n = rendered.text.utf16.count
        guard n > 0 else { return nil }
        let first = start(client)
        // 1文字では判別できないため、過去の判定結果を使う
        guard n > 1 else { return CellWidth.uniform.contains(app) && first.height > 0 ? first : nil }
        var last = NSRect.zero
        _ = client.attributes(forCharacterIndex: n - 1, lineHeightRectangle: &last)
        guard first == last, first.height > 0 else { return nil }
        CellWidth.uniform.insert(app)
        return first
    }

    private func lineRect(at offset: Int, _ client: any IMKTextInput) -> NSRect {
        if offset < rendered.text.utf16.count, let start = startWithoutPositions(client) {
            return CellWidth.rect(
                of: offset..<rendered.text.utf16.count, in: rendered.text, start: start,
                cell: CellWidth.known(app, start.height) ?? CellWidth.usual(start.height), app: app)
        }
        var line = NSRect.zero
        _ = client.attributes(forCharacterIndex: offset, lineHeightRectangle: &line)
        if line.height > 0, offset > 0 { return line }
        // 位置を返さないアプリでは、文字の範囲で問い合わせ直す
        // Chrome は先頭の位置としてカーソルの位置を返すため、左側にあるほうを使う
        let marked = client.markedRange()
        if marked.location != NSNotFound {
            let first = client.firstRect(
                forCharacterRange: NSRange(location: marked.location + offset, length: 1), actualRange: nil)
            if first.height >= 1,
                line.height == 0 || abs(first.minY - line.minY) < line.height && first.minX < line.minX
            {
                line = first
            }
        }
        if line.height == 0, offset > 0 { _ = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &line) }
        // 位置が不明な場合は、画面の隅ではなくポインタの近くに表示する
        return line.height > 0 ? line : NSRect(origin: NSEvent.mouseLocation, size: NSSize(width: 0, height: 20))
    }

    // MARK: 確定

    /// 英数キーでの切り替え、別の場所のクリック、アプリの切り替えなどでシステムから呼ばれる
    override func commitComposition(_ sender: Any!) {
        // Safari は変換中に入力欄を再生成すると未確定文字列を本文として確定するため、二重入力を防ぐ
        // markedRange を返さないアプリでは、文字の消失を防ぐため通常どおり確定する
        guard hasReportedMarkedRange, !rendered.text.isEmpty, let client = client(),
            client.markedRange().location == NSNotFound,
            client.selectedRange().location != NSNotFound
        else { return composer.commit() }
        isCommittedByClient = true
        defer { isCommittedByClient = false }
        // 変換の応答を待つと、その間に未確定文字列が新しい入力欄へ書き込まれる
        composer.apply { $0.commitVisible() }
    }

    /// 選択範囲があればその部分を、なければ直前に確定した文を未確定文字列に戻す
    private func reconvert() {
        guard session.isEmpty, let client = client() else { return }
        let caret = client.selectedRange()
        guard caret.location != NSNotFound else { return }
        if caret.length > 0 {
            // ターミナルは選択範囲の文字を返しても、置き換えには対応していない
            // 範囲を半分にしても同じ文字列を返すことで判別する
            let half = NSRange(location: caret.location, length: (caret.length + 1) / 2)
            guard caret.length <= TextReading.limit * 2, let text = client.attributedSubstring(from: caret)?.string,
                text.utf16.count == caret.length,
                client.attributedSubstring(from: half)?.string.utf16.count == half.length,
                let words = TextReading.words(text)
            else { return }
            let left = line(before: caret.location, client) ?? ""
            reconversionRange = caret
            return composer.apply { $0.reconvert(words, left: left) }
        }
        guard let text = session.lastText, caret.location >= text.utf16.count else { return }
        let range = NSRange(location: caret.location - text.utf16.count, length: text.utf16.count)
        guard client.attributedSubstring(from: range)?.string == text else { return }
        let left = line(before: range.location, client)
        reconversionRange = range
        composer.apply { $0.reconvertLast(left: left) }
    }

    /// キー入力の遅延を防ぐため、最初の1文字を表示した後に読む
    private func readContext(_ client: any IMKTextInput) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.session.isEmpty else { return }
            let marked = client.markedRange()
            let end = marked.location != NSNotFound ? marked.location : client.selectedRange().location
            guard end != NSNotFound, let line = self.line(before: end, client) else { return }
            self.composer.apply { $0.setContext(line) }
        }
    }

    private func line(before end: Int, _ client: any IMKTextInput) -> String? {
        let start = max(0, end - 40)
        guard end > start else { return "" }
        return client.attributedSubstring(from: NSRange(location: start, length: end - start))?.string
            .split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init)
    }

    // MARK: クライアントの切り替え

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        Self.active = self
        takeOver()
        (sender as? any IMKTextInput)?.overrideKeyboard(withKeyboardNamed: "com.apple.keylayout.ABC")
        refresh()
    }

    override func deactivateServer(_ sender: Any!) {
        commitComposition(sender)
        // 右⌘ → 左⌘ → 右⌘ と続けて押したときに、2回押しと判定しない
        Shared.lastKana = 0
        if Self.active === self {
            hidePalettes()
            Self.active = nil
        }
        super.deactivateServer(sender)
    }

    func takeOver() {
        app = client()?.bundleIdentifier() ?? ""
        composer.apply {
            $0.resume(context: Shared.context.text, last: Shared.last, isElsewhere: Shared.context.app != self.app)
            return []
        }
    }

    override func hidePalettes() {
        Shared.panel.hide()
        Shared.marker.hide()
    }

    static func reload() { if let active { active.refresh() } else { apply() } }

    /// 変更がなければ何もしない
    private func refresh() {
        composer.configure(options: Settings.options, weights: Settings.engine.weights)
        Self.apply()
    }

    private static func apply() {
        Shared.engine.start(Settings.link)
        Shared.phrases.learns = !Settings.isPrivate
    }

    // MARK: 入力メニュー

    override func menu() -> NSMenu! {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, isOn: Bool = false, key: Shortcut? = nil) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key?.equivalent ?? "")
            item.keyEquivalentModifierMask = key?.modifiers ?? []
            item.state = isOn ? .on : .off
            item.target = self
        }
        func add(_ s: Switch, _ action: Selector) { add(s.title, action, isOn: Settings.isOn(s)) }
        add(.predicts, #selector(togglePredicts(_:)))
        add(.fixesTypos, #selector(toggleFixes(_:)))
        add(Switch.fullWidthDigits.title, #selector(toggleDigits(_:)), isOn: Settings.options.fullWidthDigits)
        add("変換学習", #selector(togglePrivate(_:)), isOn: !Settings.isOn(.isPrivate))
        add(.marksClause, #selector(toggleMark(_:)))
        add(.editsInPlace, #selector(toggleEditsInPlace(_:)))
        menu.addItem(.separator())
        // メニュー項目のショートカットにすると、ターミナルなどのアプリに届く前にシステムが処理する
        add(KeyAction.reconvert.title, #selector(reconvertFromMenu(_:)), key: Settings.bindings[.reconvert])
        menu.addItem(.separator())
        if EngineKind.hasMedium {
            add("変換モデル: " + EngineKind.nano.title, #selector(useNano(_:)), isOn: Settings.engine == .nano)
            add("変換モデル: " + EngineKind.medium.title, #selector(useMedium(_:)), isOn: Settings.engine == .medium)
            menu.addItem(.separator())
        }
        add("変換学習をリセット…", #selector(resetLearning(_:)))
        menu.addItem(.separator())
        add("キーボードショートカット", #selector(showKeys(_:)))
        add("設定…", #selector(openSettings(_:)))
        return menu
    }

    @objc func togglePredicts(_ sender: Any?) {
        Settings.toggle(.predicts)
        refresh()
    }
    @objc func toggleFixes(_ sender: Any?) {
        Settings.toggle(.fixesTypos)
        refresh()
    }
    @objc func toggleDigits(_ sender: Any?) {
        Settings.toggleDigits()
        refresh()
    }
    @objc func togglePrivate(_ sender: Any?) {
        Settings.toggle(.isPrivate)
        refresh()
    }
    @objc func toggleMark(_ sender: Any?) {
        Settings.toggle(.marksClause)
        refresh()
    }
    @objc func toggleEditsInPlace(_ sender: Any?) {
        Settings.toggle(.editsInPlace)
        refresh()
    }
    @objc func useNano(_ sender: Any?) {
        Settings.engine = .nano
        refresh()
    }
    @objc func useMedium(_ sender: Any?) {
        Settings.engine = .medium
        refresh()
    }
    @objc func showKeys(_ sender: Any?) { Errands.showKeys() }
    @objc func openSettings(_ sender: Any?) { Errands.openSettings() }
    @objc func reconvertFromMenu(_ sender: Any?) { reconvert() }

    @objc func resetLearning(_ sender: Any?) { Errands.confirmReset() }
}
