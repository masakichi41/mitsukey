import Foundation
import MitsukeyCore
import os

/// 変換の回数と速度の統計で、入力した文字、読み、アプリ名は含めない
public struct Tally: Sendable, Equatable {
    public static let onTimeLimit = Double(MitsukeyCore.Timer.wait.milliseconds) / 1000

    /// 次のキー入力で不要になった依頼は、入力が速いほど悪い値になるため含めない
    public var asked = 0
    public var answered = 0, inTime = 0
    /// 応答時間の合計
    public var seconds = 0.0
    public var stops = 0

    public init(asked: Int = 0, answered: Int = 0, inTime: Int = 0, seconds: Double = 0, stops: Int = 0) {
        self.asked = asked
        self.answered = answered
        self.inTime = inTime
        self.seconds = seconds
        self.stops = stops
    }

    public var rate: Double? { asked > 0 ? Double(inTime) / Double(asked) : nil }
    public var average: Double? { answered > 0 ? seconds / Double(answered) : nil }

    static let lowRateThreshold = 0.99
    public var isLow: Bool { rate.map { $0 < Self.lowRateThreshold } ?? false }

    public var averageText: String? { average.map { "\(Int(($0 * 1000).rounded()))ミリ秒" } }
    /// 1回でも間に合わなければ 100% と表示しないよう、小数第2位以下を切り捨てる
    public var rateText: String? {
        rate.map { $0 == 1 ? "100%" : String(format: "%.1f%%", ($0 * 1000).rounded(.down) / 10) }
    }
    public var stopsText: String? { asked == 0 && stops == 0 ? nil : "\(stops)回" }

    static func += (a: inout Tally, b: Tally) {
        a.asked += b.asked
        a.answered += b.answered
        a.inTime += b.inTime
        a.seconds += b.seconds
        a.stops += b.stops
    }
}

/// かなの変換とキー入力のままの変換は、同時に依頼することがあるため別々に管理する
struct TallyWaits: Sendable {
    enum Lane: Sendable { case kana, keys }
    private struct Wait {
        var id: Int, engine: EngineKind
        /// 最新の依頼の時刻と、応答が途絶えた時刻
        var asked: UInt64, since: UInt64
    }
    private var waiting: [Lane: Wait] = [:]
    private var last = 0

    /// 前の依頼は不要になるため、通常は数えない
    /// onTimeLimit を超えて応答がない場合は missed として返し、連続入力中のハングも数える
    mutating func ask(_ lane: Lane, _ engine: EngineKind, now: UInt64) -> (id: Int, missed: EngineKind?) {
        last += 1
        let old = waiting[lane]
        waiting[lane] = Wait(id: last, engine: engine, asked: now, since: old?.since ?? now)
        return (last, old.flatMap { Self.seconds($0.since, now) >= Tally.onTimeLimit ? $0.engine : nil })
    }

    mutating func answer(_ lane: Lane, _ id: Int, isAnswered: Bool, now: UInt64) -> (EngineKind, Tally)? {
        guard var w = waiting[lane] else { return nil }
        guard w.id == id else {
            // 集計には含めないが、変換は動作しているため since を更新する
            if isAnswered {
                w.since = w.asked
                waiting[lane] = w
            }
            return nil
        }
        waiting[lane] = nil
        let t = Self.seconds(w.asked, now)
        return (
            w.engine,
            isAnswered
                ? Tally(asked: 1, answered: 1, inTime: t <= Tally.onTimeLimit ? 1 : 0, seconds: t) : Tally(asked: 1)
        )
    }

    private static func seconds(_ from: UInt64, _ to: UInt64) -> Double { Double(to &- from) / 1e9 }
}

/// 1時間ごとの集計（8日分）と全期間の合計を、モデル別に持つ
public struct TallyBook: Sendable, Equatable {
    /// 直近7日の集計に使うため、1日多く保存する
    static let kept = 8 * 24
    private struct Key: Hashable, Sendable {
        /// 1970年からの経過時間数で、nil は全期間の合計
        var hour: Int?
        var engine: EngineKind
    }
    private var rows: [Key: Tally] = [:]

    public init() {}

    /// 現在の1時間は途中のため、hours が 24 なら23〜24時間分になる（nil は全期間）
    public func sum(_ engine: EngineKind, hours: Int?, now: Date = Date()) -> Tally {
        guard let hours else { return rows[Key(engine: engine)] ?? Tally() }
        let last = Self.hour(now)
        return rows.reduce(into: Tally()) { sum, row in
            if row.key.engine == engine, let h = row.key.hour, h > last - hours, h <= last { sum += row.value }
        }
    }

    mutating func add(_ t: Tally, _ engine: EngineKind, at date: Date) {
        rows[Key(hour: Self.hour(date), engine: engine), default: Tally()] += t
        rows[Key(engine: engine), default: Tally()] += t
    }

    mutating func merge(_ other: TallyBook) { for (k, t) in other.rows { rows[k, default: Tally()] += t } }

    /// 時計が進んでいた間に記録した、未来の時刻の分も削除する
    mutating func prune(now: Date) {
        let last = Self.hour(now)
        rows = rows.filter { k, _ in k.hour.map { $0 > last - Self.kept && $0 <= last } ?? true }
    }

    var isEmpty: Bool { rows.isEmpty }
    private static func hour(_ d: Date) -> Int { Int((d.timeIntervalSince1970 / 3600).rounded(.down)) }

    var text: String {
        rows.sorted { ($0.key.hour ?? -1, $0.key.engine.rawValue) < ($1.key.hour ?? -1, $1.key.engine.rawValue) }
            .map { k, t in
                "\(k.hour.map(String.init) ?? "all")\t\(k.engine.rawValue)\t\(t.asked)\t\(t.answered)\t\(t.inTime)\t\(Int((t.seconds * 1000).rounded()))\t\(t.stops)\n"
            }.joined()
    }

    init(_ text: String) {
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t")
            let n = f.dropFirst(2).compactMap { Int($0) }
            guard f.count == 7, n.count == 5, let engine = EngineKind(rawValue: String(f[1])),
                f[0] == "all" || Int(f[0]) != nil
            else { continue }
            rows[Key(hour: Int(f[0]), engine: engine)] = Tally(
                asked: n[0], answered: n[1], inTime: n[2], seconds: Double(n[3]) / 1000, stops: n[4])
        }
    }
}

/// キー入力の処理中は加算だけを行い、ファイルへの書き込みは入力の停止時に行う
public final class TallyLog: @unchecked Sendable {
    static let name = "tally.tsv"
    private static let interval = 180.0, lull = 3.0
    private struct State {
        var unsaved = TallyBook()
        var isScheduled = false
        var last = DispatchTime.now()
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let folder: URL
    private let queue = DispatchQueue(label: "mitsukey.tally", qos: .utility)
    /// queue の中だけで使い、初回の保存時に読み込む
    private var book: TallyBook?

    public init(_ folder: URL = HealthLog.folder) { self.folder = folder }

    func add(_ t: Tally, _ engine: EngineKind) {
        let isFirst = state.withLock { s -> Bool in
            s.unsaved.add(t, engine, at: Date())
            s.last = .now()
            defer { s.isScheduled = true }
            return !s.isScheduled
        }
        if isFirst { schedule(Self.interval) }
    }

    private func schedule(_ after: Double) {
        queue.asyncAfter(deadline: .now() + after) { [weak self] in
            guard let self else { return }
            let idle = state.withLock { Double(DispatchTime.now().uptimeNanoseconds - $0.last.uptimeNanoseconds) / 1e9 }
            if idle < Self.lull { schedule(Self.lull) } else { save() }
        }
    }

    public func flush() { queue.sync { save() } }

    private func save() {
        let new = state.withLock { s -> TallyBook in
            defer { s.unsaved = TallyBook() }
            s.isScheduled = false
            return s.unsaved
        }
        guard !new.isEmpty else { return }
        var all = book ?? TallyBook((try? String(contentsOf: folder.appending(path: Self.name), encoding: .utf8)) ?? "")
        all.merge(new)
        all.prune(now: Date())
        book = all
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? Data(all.text.utf8).write(to: folder.appending(path: Self.name), options: .atomic)
    }

    /// 未保存の分も含む合計で、確認ツールとテストで使う
    public var total: TallyBook {
        flush()
        return queue.sync { book } ?? TallyBook()
    }
}
