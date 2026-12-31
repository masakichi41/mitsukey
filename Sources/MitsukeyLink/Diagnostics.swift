import Foundation

/// .ips には入力した文字やユーザー名が含まれうるため、除外ではなく、含める項目を指定する
public enum Diagnostics {
    static let maximumReports = 5, maximumAgeInDays = 30.0

    /// name は IME 本体の名前で、変換エンジンと設定アプリのプロセス名もこの名前で始まる
    public static func make(
        name: String, version: String, engine: EngineKind, events: [HealthEvent], tally: TallyBook,
        reports: URL = URL.libraryDirectory.appending(path: "Logs/DiagnosticReports")
    ) -> Data {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let all: [String: Any] = [
            "app": ["version": version, "engine": engine.rawValue],
            "mac": [
                "os": "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion) (\(system("kern.osversion")))",
                "model": system("hw.model"), "chip": system("machdep.cpu.brand_string"),
                "cores": ProcessInfo.processInfo.processorCount,
                "memoryGB": Int(ProcessInfo.processInfo.physicalMemory >> 30),
            ],
            "events": events.map {
                [
                    "date": $0.date.formatted(.iso8601), "kind": $0.kind.rawValue, "engine": $0.engine.rawValue,
                    "cpu": $0.load.cpu, "gpu": $0.load.gpu, "memory": $0.load.memory, "heat": $0.load.heat,
                ]
            },
            "conversions": conversions(tally),
            "crashes": crashes(name, reports),
        ]
        return
            (try? JSONSerialization.data(
                withJSONObject: all, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    private static func conversions(_ book: TallyBook) -> [String: Any] {
        var out: [String: Any] = [:]
        for engine in EngineKind.allCases where book.sum(engine, hours: nil) != Tally() {
            out[engine.rawValue] = [("24h", 24), ("7d", 7 * 24), ("all", nil)].reduce(into: [String: Any]()) {
                let t = book.sum(engine, hours: $1.1)
                $0[$1.0] = [
                    "asked": t.asked, "answered": t.answered, "inTime": t.inTime, "stops": t.stops,
                    "milliseconds": Int((t.seconds * 1000).rounded()),
                ]
            }
        }
        return out
    }

    private static func crashes(_ name: String, _ folder: URL) -> [[String: Any]] {
        let files =
            (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func date(_ f: URL) -> Date {
            (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        return files.filter {
            $0.pathExtension == "ips" && $0.lastPathComponent.hasPrefix(name)
                && date($0).timeIntervalSinceNow > -maximumAgeInDays * 86_400
        }
        .sorted { date($0) > date($1) }.prefix(maximumReports).compactMap {
            try? String(contentsOf: $0, encoding: .utf8)
        }
        .compactMap(crash)
    }

    /// .ips の1行目は見出しで、2行目以降が本体の JSON
    static func crash(_ text: String) -> [String: Any]? {
        guard let cut = text.firstIndex(of: "\n"),
            let body = (try? JSONSerialization.jsonObject(with: Data(text[cut...].utf8))) as? [String: Any]
        else { return nil }
        func pick(_ from: Any?, _ keys: [String]) -> [String: Any] {
            (from as? [String: Any] ?? [:]).filter {
                keys.contains($0.key) && ($0.value is String || $0.value is NSNumber)
            }
        }
        let images = body["usedImages"] as? [[String: Any]] ?? []
        let threads = body["threads"] as? [[String: Any]] ?? []
        let i = body["faultingThread"] as? Int ?? -1
        func frames(_ all: Any?) -> [[String: Any]] {
            (all as? [[String: Any]] ?? []).prefix(60).map { f in
                var out = pick(f, ["imageOffset", "symbol", "symbolLocation"])
                if let n = f["imageIndex"] as? Int, images.indices.contains(n) {
                    out["image"] = images[n]["name"] as? String
                    out["uuid"] = images[n]["uuid"] as? String
                }
                return out
            }
        }
        var out = pick(body, ["procName", "captureTime", "procLaunch", "modelCode", "uptime", "bug_type"])
        out["app"] = pick(body["bundleInfo"], ["CFBundleShortVersionString", "CFBundleVersion"])
        out["os"] = pick(body["osVersion"], ["train", "build"])
        out["exception"] = pick(body["exception"], ["type", "signal"])
        out["termination"] = pick(body["termination"], ["namespace", "code"])
        out["frames"] = threads.indices.contains(i) ? frames(threads[i]["frames"]) : []
        out["exceptionFrames"] = frames(body["lastExceptionBacktrace"])
        return out
    }

    private static func system(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var bytes = [UInt8](repeating: 0, count: size)
        return sysctlbyname(name, &bytes, &size, nil, 0) == 0
            ? String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self) : ""
    }
}
