import AppKit
import MitsukeyCore
import MitsukeyLink

/// Session と変換エンジンの仲介役で、クライアントに依存しないため画面なしでテストできる
final class Composer {
    private(set) var session = Session()
    private let engine: EngineClient
    private let phrases: PhraseStore
    private let inbox = Inbox()
    var insert: (String) -> Void = { _ in }
    var update: () -> Void = {}
    /// 変換が間に合わず、表示どおりに処理を進めたときに呼ぶ
    var late: () -> Void = {}
    /// 第2引数は、再変換した場合の元の文字列
    var learn: ([Learned], String?) -> Void
    /// 再変換する前の文字列
    private var replaced: String?

    init(engine: EngineClient, phrases: PhraseStore) {
        self.engine = engine
        self.phrases = phrases
        learn = { words, replaced in
            let known = words.filter(\.isConverted)
            // 英字や記号だけの文は学習しない
            guard known.contains(where: { $0.reading.unicodeScalars.contains { (0x3041...0x3096).contains($0.value) } })
            else { return }
            engine.learn(known)
            phrases.add(words, replacing: replaced)
        }
    }

    /// ローマ字表やキーボード配列の遅延読み込みで、最初のキー入力が遅れるのを防ぐ
    static func prepare() {
        let typed = "kyouhaissue".compactMap {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: String($0), charactersIgnoringModifiers: String($0), isARepeat: false, keyCode: 0)
        }
        var session = Session()
        for e in typed {
            if let key = Key(KeyPress(e), bindings: Settings.bindings, editsInPlace: Settings.editsInPlace) {
                _ = session.handle(key)
            }
        }
        _ = session.converted(
            Conversion(
                reading: "きょうは", candidates: [Candidate(words: [Word("今日", "きょう"), Word("は", "は")], score: 0)],
                stats: nil), left: "")
        _ = session.handle(.space)
        _ = session.commitAll()
    }

    func handle(_ key: Key) -> Bool {
        let (consumed, effects) = session.handle(key)
        if consumed { perform(effects) }
        return consumed
    }

    func apply(_ body: (inout Session) -> [Effect]) { perform(body(&session)) }

    func configure(options: Session.Options, weights: JudgeWeights) {
        session.options = options
        session.use(weights)
    }

    /// 最後の入力に対する変換結果を、上限時間まで待ってから確定する
    func commit() {
        guard !session.isEmpty else { return }
        var isLate = false
        let limit = Date(timeIntervalSinceNow: Double(MitsukeyCore.Timer.wait.milliseconds) / 1000)
        // 連続入力の直後は、前の入力に対する応答が先に複数届く
        // 変換エンジンが落ちて失敗がすぐ返る場合に備え、回数にも上限を設ける
        for _ in 0..<40 {
            let (isReady, effects) = session.prepareToCommit()
            effects.forEach(request)
            guard !isReady else { break }
            guard inbox.wait(until: limit) else {
                isLate = true
                break
            }
            drain()
        }
        if isLate { late() }
        perform(session.commitAll())
    }

    /// since を渡すと、連続するタイマーで発火の遅れが累積しない
    private func perform(_ effects: [Effect], since: DispatchTime = .now()) {
        for effect in effects {
            switch effect {
            case .insert(let text): insert(text)
            case .takeBack(let text): replaced = text
            case .convert, .convertKeys, .list, .correct, .predict: request(effect)
            case .learn(let words): learn(words, replaced)
            case .timer(let timer, let token):
                let due = since + .milliseconds(timer.milliseconds)
                DispatchQueue.main.asyncAfter(deadline: due) { [weak self] in
                    guard let self else { return }
                    if timer == .lull { session.phrases = phrases.offered }
                    let missed = session.missed
                    let effects = session.fired(timer, token: token)
                    if session.missed > missed { late() }
                    perform(effects, since: due)
                }
            }
        }
        // 再変換を取り消した場合は、元の文を正しいとみなして学習に残す
        if session.isEmpty { replaced = nil }
        update()
    }

    private func request(_ effect: Effect) {
        let deliver: @Sendable (Inbox.Item?) -> Void = { [weak self, inbox] item in
            inbox.put(
                item ?? {
                    $0.unanswered(effect)
                    return []
                })
            DispatchQueue.main.async { self?.drain() }
        }
        switch effect {
        case .convert(let reading, let left, let isAhead, let others):
            engine.convert(reading, others: others, left: left, isAhead: isAhead) { c in
                deliver(c.map { c in { @Sendable in $0.converted(c, asked: reading, left: left) } })
            }
        case .convertKeys(let keys, let left, let others):
            engine.convertKeys(keys, others: others, left: left) { w in
                deliver(
                    w.map { w in { @Sendable in $0.convertedKeys(w.words, keys: w.keys, asked: keys, left: left) } })
            }
        case .list(let reading, let left):
            engine.list(reading, left: left) { c in
                deliver(c.map { c in { @Sendable in $0.listed(c, reading: reading, left: left) } })
            }
        case .correct(let keys, let left):
            engine.correct(keys, left: left) { f in
                deliver(f.map { f in { @Sendable in $0.corrected(f, keys: keys, left: left) } })
            }
        case .predict(let q):
            engine.predict(q) { r in deliver(r.map { r in { @Sendable in $0.predicted(r, for: q) } }) }
        default: break
        }
    }

    private func drain() { for item in inbox.take() { apply(item) } }
}

/// 確定の直前だけ、メインスレッドで応答の到着を待てるようにするキュー
private nonisolated final class Inbox: @unchecked Sendable {
    typealias Item = @Sendable (inout Session) -> [Effect]
    private let condition = NSCondition()
    private var items: [Item] = []

    func put(_ item: @escaping Item) {
        condition.withLock {
            items.append(item)
            condition.signal()
        }
    }

    func take() -> [Item] {
        condition.withLock {
            defer { items = [] }
            return items
        }
    }

    func wait(until limit: Date) -> Bool {
        condition.withLock {
            while items.isEmpty { if !condition.wait(until: limit) { return !items.isEmpty } }
            return true
        }
    }
}
