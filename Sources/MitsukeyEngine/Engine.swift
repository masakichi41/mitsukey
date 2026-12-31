import Foundation
import MitsukeyCore
import MitsukeyLink
import os

/// nano は GPU の混雑に影響されないよう CPU だけで動かす
/// medium は GPU で動かし、応答が遅い場合は CPU でも実行して先に返った結果を使う
public final class Engine: @unchecked Sendable {
    private final class Worker: @unchecked Sendable {
        let queue: DispatchQueue
        var backend: MitsumeBackend?
        /// 学習の削除を取り消すためのデータ
        var forgotten: [Word: String] = [:]
        init(_ name: String) { queue = DispatchQueue(label: "mitsukey.engine." + name, qos: .userInteractive) }
    }

    private struct State {
        /// 古い要求を破棄するための番号（かなとローマ字の変換は同時に要求するため別に数える）
        var latest = 0, latestKeys = 0
        /// 入力ミスの訂正が変換の要求を破棄しないよう、別に数える
        var latestFix = 0
        var kind: EngineKind?
        var learns = true
        var isCongested = false
        var lastGPUAttempt: UInt64 = 0
        var saveGeneration = 0
    }

    private static let gpuTimeoutMilliseconds = 100, gpuRetryMilliseconds = 1_000
    private let main = Worker("main"), backup = Worker("backup")
    private let reading = DispatchQueue(label: "mitsukey.engine.reading", qos: .userInteractive)
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let models: [URL], learning: URL
    /// reading キューでだけ使う
    private var reader: ReadingModel?

    /// models は優先順で、nano/ medium/ reading.gguf を含むフォルダ
    public init(models: [URL], learning: URL) {
        self.models = models
        self.learning = learning
        try? FileManager.default.createDirectory(
            at: learning, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func model(_ name: String) -> URL {
        let places = models.map { $0.appendingPathComponent(name) }
        return places.first { FileManager.default.fileExists(atPath: $0.path) } ?? places[0]
    }

    public func configure(
        kind: EngineKind, words: [UserWord], learns: Bool, showsEmoji: Bool = true, usesWords: Bool = true,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        let changed = state.withLock { s -> Bool in
            defer {
                s.kind = kind
                s.learns = learns
                s.isCongested = false
            }
            return s.kind != kind
        }
        if changed {
            reading.async {
                if self.reader == nil { self.reader = ReadingModel(path: self.model("reading.gguf").path) }
                _ = self.reader?.stats(reading: "あいうえお", context: "")
            }
        }
        for (worker, isMain) in [(main, true), (backup, false)] {
            worker.queue.async {
                if changed {
                    worker.backend = nil
                    if isMain || kind == .medium {
                        let gpu = kind == .medium && isMain
                        // nano を複数スレッドにすると、CPU の高負荷時に互いを待って遅くなる
                        worker.backend = MitsumeBackend(
                            directory: self.model(kind.rawValue), gpu: gpu, threads: kind == .nano ? 1 : 0)
                        worker.backend?.loadLearning(self.learning)
                        _ = worker.backend?.convert("あいうえお", left: "")
                    }
                }
                worker.backend?.showEmoji(showsEmoji)
                // 登録語の変更が学習内容にも反映された場合は保存する
                if worker.backend?.setWords(words, uses: usesWords) == true, isMain {
                    worker.backend?.saveLearning(self.learning)
                }
                if isMain { completion(worker.backend != nil) }
            }
        }
    }

    /// isAhead（先読み）の要求は、ほかの要求を破棄しない
    public func convert(
        id: Int, reading: String, others: [String] = [], left: String, isAhead: Bool,
        completion: @escaping @Sendable (Conversion?) -> Void
    ) {
        if !isAhead { state.withLock { $0.latest = max($0.latest, id) } }
        let group = DispatchGroup()
        let stats = OSAllocatedUnfairLock<ReadingStats?>(initialState: nil)
        group.enter()
        self.reading.async {
            if self.isLatest(id) {
                let s = self.reader?.stats(reading: reading, context: left)
                stats.withLock { $0 = s }
            }
            group.leave()
        }
        race({ self.isLatest(id) }, { $0.convert(reading, others: others, left: left) }) { best in
            guard let best else { return completion(nil) }
            // 学習の停止中はカタカナの確定履歴が分からないため、英語表記だけではサジェストしない
            let learns = self.state.withLock { $0.learns }
            let hints = best.candidates.filter { $0.kind != nil }.map {
                var h = $0
                if !learns, h.kind == .english { h.kind = .spelling }
                return h
            }
            group.notify(queue: self.reading) {
                let s =
                    best.reading == reading
                    ? stats.withLock { $0 } : self.reader?.stats(reading: best.reading, context: left)
                completion(
                    Conversion(
                        reading: best.reading, candidates: best.candidates.filter { $0.kind == nil }, hints: hints,
                        stats: s, rereading: best.other))
            }
        }
    }

    /// 結果の keys は others のいずれかの場合がある
    public func convertKeys(
        id: Int, keys: String, others: [String] = [], left: String,
        completion: @escaping @Sendable ((keys: String, words: [KeyWord])?) -> Void
    ) {
        state.withLock { $0.latestKeys = max($0.latestKeys, id) }
        race(
            { self.state.withLock { $0.latestKeys <= id } }, { $0.convertKeys(keys, others: others, left: left) },
            completion: completion)
    }

    /// 訂正候補を出すための、元の読みとの差と、次点との差の下限（対数確率）
    static let minimumGain = 10.0, minimumLead = 4.0
    /// 訂正候補を出すためのスコア差の下限（英字が残る場合は英単語かもしれないため厳しくする）
    static let scoreMargin = 10.0, strictScoreMargin = 15.0

    /// 読みモデルで選び、変換エンジンのスコアでも確かめる（変換が要求されたら中断する）
    public func correct(id: Int, keys: String, left: String, completion: @escaping @Sendable (Typo.Fix?) -> Void) {
        let (latest, latestKeys) = state.withLock { s in
            s.latestFix = max(s.latestFix, id)
            return (s.latest, s.latestKeys)
        }
        let isWanted: @Sendable () -> Bool = {
            self.state.withLock { $0.latestFix <= id && $0.latest == latest && $0.latestKeys == latestKeys }
        }
        reading.async {
            guard isWanted(), let fix = self.reader?.correction(of: keys, context: left, isWanted: isWanted),
                fix.gain >= Self.minimumGain, fix.lead >= Self.minimumLead
            else { return completion(nil) }
            let scoreMargin =
                Typo.reading(of: keys).contains { $0.isASCII && $0.isLetter }
                ? Self.strictScoreMargin : Self.scoreMargin
            // 間に変換の要求が入れるよう、1回ずつ実行する
            self.race(isWanted, { $0.convert(fix.reading, left: left).first }) { fixed in
                guard let fixed = fixed ?? nil else { return completion(nil) }
                self.race(isWanted, { $0.score(keys, left: left) }) { typed in
                    guard let typed, fixed.score - typed >= scoreMargin else { return completion(nil) }
                    var fix = fix
                    fix.words = fixed.words
                    completion(fix)
                }
            }
        }
    }

    /// 変換が要求されたら中断する
    public func predict(_ q: Prediction.Query, completion: @escaping @Sendable ([Choice]) -> Void) {
        let (latest, latestKeys) = state.withLock { ($0.latest, $0.latestKeys) }
        let isWanted: @Sendable () -> Bool = {
            self.state.withLock { $0.latest == latest && $0.latestKeys == latestKeys }
        }
        reading.async {
            guard isWanted(), let reader = self.reader,
                let guess = reader.guess(after: q.reading, context: q.left, isWanted: isWanted)
            else { return completion([]) }
            let past = q.past.filter {
                reader.isNatural(String($0.words.reading.dropFirst(q.typed.count)), from: q.reading.count)
            }
            guard guess.isLong else { return completion(Prediction.rows(q, guess, words: [], past: past)) }
            // 読みモデルの予測はかなのため、区切りと表記は変換エンジンで決める
            self.race(isWanted, { $0.convert(q.typed + guess.text, left: q.before).first?.words ?? [] }) {
                completion(Prediction.rows(q, guess, words: $0 ?? [], past: past))
            }
        }
    }

    /// モデルを読み込めていない場合は nil
    public func list(_ reading: String, left: String, completion: @escaping @Sendable ([Choice]?) -> Void) {
        race({ true }, { $0.list(reading, left: left) }, completion: completion)
    }

    // MARK: 学習

    public func learn(_ words: [Learned]) {
        guard state.withLock({ $0.learns }) else { return }
        for w in [main, backup] { w.queue.async { w.backend?.learn(words) } }
        // 連続した確定をまとめて保存する
        let turn = state.withLock { s -> Int in
            s.saveGeneration += 1
            return s.saveGeneration
        }
        main.queue.asyncAfter(deadline: .now() + 2) {
            guard self.state.withLock({ $0.saveGeneration }) == turn else { return }
            self.main.backend?.saveLearning(self.learning)
        }
    }

    public func forget(_ word: Word) {
        for w in [main, backup] {
            w.queue.async { if let rows = w.backend?.forget(word), !rows.isEmpty { w.forgotten[word] = rows } }
        }
        main.queue.async { self.main.backend?.saveLearning(self.learning) }
    }

    public func restore(_ word: Word) {
        for w in [main, backup] {
            w.queue.async { if let rows = w.forgotten.removeValue(forKey: word) { w.backend?.restore(rows) } }
        }
        main.queue.async { self.main.backend?.saveLearning(self.learning) }
    }

    public func forgetLearning() {
        for w in [main, backup] {
            w.queue.async {
                w.backend?.clearLearning()
                w.forgotten = [:]
            }
        }
        // 予約済みの保存を取り消し、削除したファイルが再作成されるのを防ぐ
        state.withLock { $0.saveGeneration += 1 }
        main.queue.async { LearningFiles.remove(LearningFiles.engine, in: self.learning) }
    }

    private func isLatest(_ id: Int) -> Bool { state.withLock { $0.latest <= id } }

    /// GPU と CPU のうち先に返った結果を使う（破棄した要求は nil）
    private func race<T: Sendable>(
        _ isWanted: @escaping @Sendable () -> Bool, _ work: @escaping @Sendable (MitsumeBackend) -> T,
        completion: @escaping @Sendable (T?) -> Void
    ) {
        let start = DispatchTime.now().uptimeNanoseconds
        let answered = OSAllocatedUnfairLock(initialState: false)
        @Sendable func answer(_ v: T?) {
            if answered.withLock({
                let first = !$0
                $0 = true
                return first
            }) {
                completion(v)
            }
        }
        @Sendable func run(_ worker: Worker, onAnswer: @escaping @Sendable (Int) -> Void) {
            worker.queue.async {
                guard !answered.withLock({ $0 }) else { return }
                guard isWanted(), let backend = worker.backend else { return answer(nil) }
                let value = work(backend)
                onAnswer(Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000))
                answer(value)
            }
        }
        let (hasBackup, congested, tryMain) = state.withLock { s -> (Bool, Bool, Bool) in
            let due = !s.isCongested || start - s.lastGPUAttempt > UInt64(Self.gpuRetryMilliseconds) * 1_000_000
            if due { s.lastGPUAttempt = start }
            return (s.kind == .medium, s.isCongested, due)
        }
        if tryMain || !hasBackup {
            run(main) { ms in self.state.withLock { $0.isCongested = hasBackup && ms > Self.gpuTimeoutMilliseconds } }
        }
        guard hasBackup else { return }
        if congested { return run(backup) { _ in } }
        backup.queue.asyncAfter(deadline: .now() + .milliseconds(Self.gpuTimeoutMilliseconds)) {
            guard !answered.withLock({ $0 }), isWanted() else { return }
            self.state.withLock { $0.isCongested = true }
            run(self.backup) { _ in }
        }
    }
}
