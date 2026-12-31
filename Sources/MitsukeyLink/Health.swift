import Foundation
import IOKit

/// 変換の遅延と変換エンジンの停止の記録で、入力した文字、読み、アプリ名は含めない
public struct HealthEvent: Sendable, Equatable {
    public enum Kind: String, Sendable {
        /// 変換が時間内に届かず、表示どおりに処理を進めた
        case late
        case crashed, hung, recovered
    }
    public var date: Date, kind: Kind, engine: EngineKind, load: MacLoad

    var text: String {
        ([String(format: "%.1f", date.timeIntervalSince1970), kind.rawValue, engine.rawValue]
            + load.values.map(String.init)).joined(separator: "\t")
    }

    init(date: Date, kind: Kind, engine: EngineKind, load: MacLoad) {
        self.date = date
        self.kind = kind
        self.engine = engine
        self.load = load
    }

    init?(_ line: Substring) {
        let f = line.split(separator: "\t").map(String.init)
        guard f.count == 7, let t = Double(f[0]), let kind = Kind(rawValue: f[1]),
            let engine = EngineKind(rawValue: f[2]), let load = MacLoad(f[3...].compactMap(Int.init))
        else { return nil }
        self.init(date: Date(timeIntervalSince1970: t), kind: kind, engine: engine, load: load)
    }

    public static func read(_ text: String) -> [HealthEvent] {
        text.split(separator: "\n").compactMap { HealthEvent($0) }
    }
}

public struct MacLoad: Sendable, Equatable {
    /// 使用率（%）で、GPU を取得できない場合は -1
    public var cpu: Int, gpu: Int
    /// メモリの逼迫度（1: 正常、2: 警告、4: 危険）
    public var memory: Int
    /// 熱による制限の強さ（0〜3）
    public var heat: Int

    var values: [Int] { [cpu, gpu, memory, heat] }
    init?(_ v: [Int]) {
        guard v.count == 4 else { return nil }
        cpu = v[0]
        gpu = v[1]
        memory = v[2]
        heat = v[3]
    }

    /// 0.2秒かかるため、キー入力を処理するスレッドからは呼ばない
    static func measure() -> MacLoad {
        let before = ticks()
        Thread.sleep(forTimeInterval: 0.2)
        let after = ticks()
        let all = after.all &- before.all
        var memory: Int32 = 1
        var size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &memory, &size, nil, 0)
        return MacLoad([
            all == 0 ? 0 : Int((after.busy &- before.busy) * 100 / all), graphics(), Int(memory),
            ProcessInfo.processInfo.thermalState.rawValue,
        ])!
    }

    private static func ticks() -> (busy: UInt64, all: UInt64) {
        var info = host_cpu_load_info()
        var n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &n)
            }
        }
        // USER、SYSTEM、IDLE、NICE の順
        let t = info.cpu_ticks
        let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3)
        return (busy, busy + UInt64(t.2))
    }

    private static func graphics() -> Int {
        var all: io_iterator_t = 0
        var most = -1
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &all) == KERN_SUCCESS
        else { return -1 }
        defer { IOObjectRelease(all) }
        while case let one = IOIteratorNext(all), one != 0 {
            let stats =
                IORegistryEntryCreateCFProperty(one, "PerformanceStatistics" as CFString, nil, 0)?.takeRetainedValue()
                as? [String: Any]
            most = max(most, stats?["Device Utilization %"] as? Int ?? -1)
            IOObjectRelease(one)
        }
        return most
    }
}

/// 設定アプリに表示する変換エンジンの状態
public enum Health: Sendable, Equatable {
    case fine
    case slow(Reason)
    /// 停止回数と最後の復帰時刻（復帰していない場合は nil）
    case stopped(Int, recovered: Date?)

    /// CPU や GPU の使用率が高いだけでは遅延しないため、どちらが原因かは示さない
    public enum Reason: Sendable, Equatable { case memory, heat, load, unknown }

    /// 標準モデルは CPU や GPU の負荷が高くても遅延しないため、5分に3回で異常とみなす
    static let lateWindow = 300.0, lateThreshold = 3, stopWindow = 3600.0

    public static func judge(_ events: [HealthEvent], engine: EngineKind? = nil, now: Date = Date()) -> Health {
        let stops = events.filter {
            [.crashed, .hung].contains($0.kind) && now.timeIntervalSince($0.date) < stopWindow
        }
        if let last = stops.last {
            return .stopped(stops.count, recovered: events.last { $0.kind == .recovered && $0.date >= last.date }?.date)
        }
        let late = events.filter {
            $0.kind == .late && (engine == nil || $0.engine == engine) && now.timeIntervalSince($0.date) < lateWindow
        }
        guard late.count >= lateThreshold else { return .fine }
        func most(_ ok: (HealthEvent) -> Bool) -> Bool { late.count(where: ok) * 2 > late.count }
        if most({ $0.load.memory >= 4 }) { return .slow(.memory) }
        if most({ $0.load.heat >= 2 }) { return .slow(.heat) }
        if most({ $0.load.cpu >= 90 || $0.load.gpu >= 90 }) { return .slow(.load) }
        return .slow(.unknown)
    }
}

@MainActor public final class HealthReader {
    public private(set) var events: [HealthEvent] = []
    public private(set) var tally = TallyBook()
    public var onUpdate: () -> Void = {}
    private let folder: URL
    private let watch = FolderWatch()

    public init(_ folder: URL = HealthLog.folder) { self.folder = folder }

    public func reload() {
        watch.start(folder) { [weak self] in self?.reload() }
        func text(_ name: String) -> String {
            (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? ""
        }
        let new = (HealthEvent.read(text(HealthLog.name)), TallyBook(text(TallyLog.name)))
        guard new != (events, tally) else { return }
        (events, tally) = new
        onUpdate()
    }
}

/// キー入力を遅らせないよう、計測と書き込みは優先度の低いキューで行う
public final class HealthLog: @unchecked Sendable {
    public static let folder = URL.applicationSupportDirectory.appending(path: "Mitsukey/Health"), name = "events.tsv"
    static let maximumEvents = 500, maximumAgeInDays = 14.0
    private let folder: URL
    private let clock: @Sendable () -> Date
    private let measure: @Sendable () -> MacLoad
    private let lateDelay: Double
    private let queue = DispatchQueue(label: "mitsukey.health", qos: .utility)
    // 以下は queue の中だけで使う
    private var events: [HealthEvent] = [], isLoaded = false, isWaiting = false

    public convenience init(_ folder: URL = HealthLog.folder) {
        self.init(folder, now: { Date() }, measure: { MacLoad.measure() })
    }

    /// テストでは、時刻、負荷の計測、遅延をまとめて保存するまでの秒数を差し替える
    init(
        _ folder: URL, now: @escaping @Sendable () -> Date, measure: @escaping @Sendable () -> MacLoad,
        lateDelay: Double = 2
    ) {
        self.folder = folder
        clock = now
        self.measure = measure
        self.lateDelay = lateDelay
    }

    public func add(_ kind: HealthEvent.Kind, _ engine: EngineKind) {
        let now = clock()
        queue.async { [self] in
            load()
            if kind == .late, let last = events.last, last.kind == .late, now.timeIntervalSince(last.date) < 1 {
                return
            }
            events.append(HealthEvent(date: now, kind: kind, engine: engine, load: measure()))
            guard !isWaiting else { return }
            isWaiting = true
            queue.asyncAfter(deadline: .now() + (kind == .late ? lateDelay : 0)) { [self] in
                isWaiting = false
                save()
            }
        }
    }

    private func load() {
        guard !isLoaded else { return }
        isLoaded = true
        events = HealthEvent.read((try? String(contentsOf: folder.appending(path: Self.name), encoding: .utf8)) ?? "")
    }

    private func save() {
        let now = clock()
        events = Array(
            events.filter { $0.date.timeIntervalSince(now) > -Self.maximumAgeInDays * 86_400 }.suffix(
                Self.maximumEvents))
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? Data((events.map(\.text).joined(separator: "\n") + "\n").utf8).write(
            to: folder.appending(path: Self.name), options: .atomic)
    }

    /// テスト用
    func finish() { queue.sync { if isWaiting { save() } } }
}
