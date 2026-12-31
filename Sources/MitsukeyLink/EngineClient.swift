import Foundation
import MitsukeyCore
import XPC
import os

/// XPC サービスの変換エンジンに接続し、クラッシュやハングの際は再起動する
/// どのスレッドからも呼び出せ、応答は専用のキューで届く
public final class EngineClient: @unchecked Sendable {
    /// App/Engine-Info.plist の CFBundleIdentifier と同じ値にする
    public static let service = AppID.host + ".Engine"

    public struct Configuration: Sendable, Equatable {
        public var kind = EngineKind.nano
        public var words: [UserWord] = []
        public var learns = true
        public var showsEmoji = true
        /// 無効の場合も、学習済みの登録語を消さずに除外できるよう、登録語の一覧は渡す
        public var usesWords = true
        public init() {}
    }

    private struct State {
        var settings = Configuration()
        var session: XPCSession?
        /// 再起動のたびに増やし、古い接続からの応答や失敗を区別する
        var epoch = 0
        var pid: Int32 = 0
        var isReady = false
        var nextID = 0
        /// 応答待ちの依頼と送信時刻（ナノ秒）
        /// スリープ復帰直後にハングと誤判定しないよう、スリープ中に進まない時計で測る
        var waiting: [Int: UInt64] = [:]
        var isWatching = false
        var restarts: [Date] = []
        /// 停止してから、まだ変換できる状態に戻っていない
        var isDown = false
        var waits = TallyWaits()
    }

    /// ハングとみなすまでの秒数（loadLimit はモデルの読み込み中）
    private static let hangLimit = 3.0, loadLimit = 20.0
    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let queue = DispatchQueue(label: "mitsukey.link", qos: .userInteractive)
    private let log = Logger(category: "engine")

    /// 変換エンジンの停止時と復帰時に呼ぶ
    private let onHealthEvent: @Sendable (HealthEvent.Kind, EngineKind) -> Void
    private let tally: TallyLog?

    public init(
        onHealthEvent: @escaping @Sendable (HealthEvent.Kind, EngineKind) -> Void = { _, _ in }, tally: TallyLog? = nil
    ) {
        self.onHealthEvent = onHealthEvent
        self.tally = tally
    }

    public func start(_ settings: Configuration) {
        let isNew = state.withLockUnchecked { s -> Bool in
            defer { s.settings = settings }
            // 読み込み中は、ハングとみなすまでの時間を長くする（loadLimit）
            if s.settings.kind != settings.kind { s.isReady = false }
            return s.session == nil || s.settings != settings
        }
        guard isNew else { return }
        queue.async { self.configure() }
    }

    public var isReady: Bool { state.withLockUnchecked { $0.isReady } }
    public var pid: Int32 { state.withLockUnchecked { $0.pid } }

    public func convert(
        _ reading: String, others: [String] = [], left: String, isAhead: Bool,
        reply: @escaping @Sendable (Conversion?) -> Void
    ) {
        // 先読みの変換はユーザーを待たせないため、統計に含めない
        let done = isAhead ? nil : clock(.kana)
        send({ .convert(id: $0, reading: reading, others: others, left: left, isAhead: isAhead) }) {
            if case .conversion(let c)? = $0 {
                done?(true)
                reply(c)
            } else {
                done?(false)
                reply(nil)
            }
        }
    }

    public func convertKeys(
        _ keys: String, others: [String] = [], left: String,
        reply: @escaping @Sendable ((keys: String, words: [KeyWord])?) -> Void
    ) {
        let done = clock(.keys)
        send({ .convertKeys(id: $0, keys: keys, others: others, left: left) }) {
            if case .keys(let w, let k)? = $0 {
                done?(true)
                reply((k, w))
            } else {
                done?(false)
                reply(nil)
            }
        }
    }

    /// 応答時間の計測を始め、応答時に呼ぶクロージャを返す
    private func clock(_ lane: TallyWaits.Lane) -> (@Sendable (_ isAnswered: Bool) -> Void)? {
        guard let tally else { return nil }
        let asked = state.withLockUnchecked { s in
            // 初回の読み込み中とモデルの切り替え中は数えず、停止からの再起動中は数える
            s.isReady || s.isDown
                ? s.waits.ask(lane, s.settings.kind, now: DispatchTime.now().uptimeNanoseconds) : nil
        }
        guard let (id, missed) = asked else { return nil }
        if let missed { tally.add(Tally(asked: 1), missed) }
        return { [weak self] isAnswered in
            let now = DispatchTime.now().uptimeNanoseconds
            let one = self?.state.withLockUnchecked { $0.waits.answer(lane, id, isAnswered: isAnswered, now: now) }
            if let (engine, t) = one ?? nil { tally.add(t, engine) }
        }
    }

    public func list(_ reading: String, left: String, reply: @escaping @Sendable ([Choice]?) -> Void) {
        send({ _ in .list(reading: reading, left: left) }) {
            if case .choices(let c)? = $0 { reply(c) } else { reply(nil) }
        }
    }

    public func correct(_ keys: String, left: String, reply: @escaping @Sendable (Typo.Fix?) -> Void) {
        send({ .correct(id: $0, keys: keys, left: left) }) {
            if case .fix(let f)? = $0 { reply(f) } else { reply(nil) }
        }
    }

    public func predict(_ q: Prediction.Query, reply: @escaping @Sendable ([Choice]?) -> Void) {
        send({ _ in .predict(q) }) { if case .choices(let c)? = $0 { reply(c) } else { reply(nil) } }
    }

    public func learn(_ words: [Learned]) { send({ _ in .learn(words) }) { _ in } }
    public func forget(_ word: Word) { send({ _ in .forget(word) }) { _ in } }
    public func restore(_ word: Word) { send({ _ in .restore(word) }) { _ in } }
    public func forgetLearning() { send({ _ in .forgetLearning }) { _ in } }
    /// テスト専用
    public func test(_ fault: Request.Fault) { send({ _ in .fault(fault) }) { _ in } }

    // MARK: 接続

    private func configure() {
        let (s, isNew) = state.withLockUnchecked { ($0.settings, $0.pid == 0) }
        if isNew {
            send({ _ in .hello }) { [weak self] r in
                if case .ready(let pid, _)? = r { self?.state.withLockUnchecked { $0.pid = pid } }
            }
        }
        send({ _ in
            .configure(kind: s.kind, words: s.words, learns: s.learns, showsEmoji: s.showsEmoji, usesWords: s.usesWords)
        }) { [weak self] r in
            guard case .ready(let pid, let isLoaded)? = r else { return }
            let isBack = self?.state.withLockUnchecked { s in
                s.pid = pid
                s.isReady = isLoaded
                defer { if isLoaded { s.isDown = false } }
                return s.isDown && isLoaded
            }
            if isBack == true { self?.onHealthEvent(.recovered, s.kind) }
            self?.log.notice("変換エンジンの準備が完了 pid=\(pid) モデルの読み込み=\(isLoaded)")
        }
    }

    private func send(_ make: @escaping @Sendable (Int) -> Request, _ reply: @escaping @Sendable (Reply?) -> Void) {
        queue.async { [self] in
            let (id, epoch) = state.withLockUnchecked { s -> (Int, Int) in
                s.nextID += 1
                s.waiting[s.nextID] = DispatchTime.now().uptimeNanoseconds
                return (s.nextID, s.epoch)
            }
            watch()
            guard let session = connect() else {
                finish(id)
                return reply(nil)
            }
            do {
                try session.send(make(id)) { [weak self] (r: Result<Reply, any Error>) in
                    self?.finish(id)
                    if case .failure(let e) = r { self?.reconnect(epoch: epoch, .crashed, "\(e)") }
                    reply(try? r.get())
                }
            } catch {
                finish(id)
                reconnect(epoch: epoch, .crashed, "\(error)")
                reply(nil)
            }
        }
    }

    private func finish(_ id: Int) { state.withLockUnchecked { _ = $0.waiting.removeValue(forKey: id) } }

    private func connect() -> XPCSession? {
        if let s = state.withLockUnchecked({ $0.session }) { return s }
        do {
            let s = try XPCSession(xpcService: Self.service, targetQueue: queue)
            state.withLockUnchecked { $0.session = s }
            return s
        } catch {
            log.error("変換エンジンに接続できません \(error)")
            return nil
        }
    }

    private func reconnect(epoch: Int, _ kind: HealthEvent.Kind, _ why: String) {
        let old = state.withLockUnchecked { s -> XPCSession?? in
            guard s.epoch == epoch else { return nil }
            s.isDown = true
            defer { s.session = nil }
            s.epoch += 1
            s.isReady = false
            s.pid = 0
            s.restarts = s.restarts.filter { $0.timeIntervalSinceNow > -60 } + [Date()]
            return s.session
        }
        guard let old else { return }
        let engine = state.withLockUnchecked { $0.settings.kind }
        onHealthEvent(kind, engine)
        tally?.add(Tally(stops: 1), engine)
        old?.cancel(reason: "再起動")
        // 起動のたびに落ちる場合は、間隔を空けて再試行する
        let count = state.withLockUnchecked { $0.restarts.count }
        log.error("変換エンジンを再起動します（1分以内に\(count)回目） \(why)")
        queue.asyncAfter(deadline: .now() + (count <= 3 ? 0 : min(30, Double(count) * 2))) { self.configure() }
    }

    /// アイドル時に CPU を起こさないよう、応答待ちの依頼がある間だけ監視する
    private func watch() {
        guard
            state.withLockUnchecked({ s in
                defer { s.isWatching = true }
                return !s.isWatching
            })
        else { return }
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.checkHang() }
    }

    private func checkHang() {
        let (pid, epoch, hung, isIdle) = state.withLockUnchecked { s in
            s.isWatching = false
            let limit = s.isReady ? Self.hangLimit : Self.loadLimit
            return (
                s.pid, s.epoch,
                s.waiting.values.contains { DispatchTime.now().uptimeNanoseconds &- $0 > UInt64(limit * 1e9) },
                s.waiting.isEmpty
            )
        }
        guard hung else {
            if !isIdle { watch() }
            return
        }
        state.withLockUnchecked { $0.waiting = [:] }
        if pid > 0 { kill(pid, SIGKILL) }
        reconnect(epoch: epoch, .hung, "返事がありません")
    }
}
