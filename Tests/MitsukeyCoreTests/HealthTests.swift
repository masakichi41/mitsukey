import Foundation
import Testing

@testable import MitsukeyCore
@testable import MitsukeyLink

@Suite struct HealthTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func event(
        _ kind: HealthEvent.Kind, _ ago: Double, _ engine: EngineKind = .nano, cpu: Int = 10, gpu: Int = 0,
        memory: Int = 1, heat: Int = 0
    ) -> HealthEvent {
        HealthEvent(
            date: now.addingTimeInterval(-ago), kind: kind, engine: engine, load: MacLoad([cpu, gpu, memory, heat])!)
    }
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("mitsukey-test-\(UUID().uuidString)")
    }

    @Test func tellsSlownessOnlyWhenItGoesOn() {
        #expect(Health.judge([], now: now) == .fine)
        #expect(Health.judge([event(.late, 5), event(.late, 3)], now: now) == .fine)
        let some = (0..<4).map { event(.late, Double($0) * 20) }
        #expect(Health.judge(some, now: now) == .slow(.unknown))
        #expect(Health.judge(some, now: now.addingTimeInterval(Health.lateWindow + 1)) == .fine)
        // ほかのモデルでの遅延は数えない
        #expect(
            Health.judge(some, engine: .medium, now: now) == .fine
                && Health.judge(some, engine: .nano, now: now) == .slow(.unknown))
        // 散発的な遅延は、件数が多くても表示しない
        #expect(Health.judge((0..<30).map { event(.late, Double($0) * 3000) }, now: now) == .fine)
    }

    /// 多くの遅延に当てはまる理由だけを表示する
    @Test func givesReasonsThatHold() {
        func reason(_ e: HealthEvent) -> Health { Health.judge([HealthEvent](repeating: e, count: 4), now: now) }
        #expect(
            reason(event(.late, 1, cpu: 100, memory: 4)) == .slow(.memory)
                && reason(event(.late, 1, cpu: 100, heat: 3)) == .slow(.heat))
        #expect(
            reason(event(.late, 1, cpu: 95)) == .slow(.load) && reason(event(.late, 1, cpu: 50)) == .slow(.unknown)
                && reason(event(.late, 1, cpu: 50, gpu: -1)) == .slow(.unknown))
        let mixed = [event(.late, 1, cpu: 100), event(.late, 2, cpu: 100), event(.late, 3), event(.late, 4)]
        #expect(Health.judge(mixed, now: now) == .slow(.unknown))
    }

    @Test func tellsStopsAndRecovery() {
        let stops = [
            event(.crashed, 900), event(.recovered, 898), event(.hung, 600), event(.recovered, 595),
            event(.crashed, 60),
        ]
        #expect(Health.judge(stops, now: now) == .stopped(3, recovered: nil))
        #expect(
            Health.judge(stops + [event(.recovered, 58)], now: now)
                == .stopped(3, recovered: now.addingTimeInterval(-58)))
        // 遅延より優先して表示し、時間がたてば消える
        #expect(
            Health.judge(
                (0..<9).map { event(.late, Double($0)) } + [event(.crashed, 0), event(.recovered, 0)], now: now)
                == .stopped(1, recovered: now))
        #expect(Health.judge(stops, now: now.addingTimeInterval(Health.stopWindow)) == .fine)
    }

    /// 連続した遅延は1秒に1件にまとめ、古い記録と上限を超えた分は削除する
    @Test func writesLittle() throws {
        let folder = folder()
        let file = folder.appending(path: HealthLog.name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let quiet = MacLoad([1, 2, 1, 0])!
        let busy = MacLoad([42, 7, 2, 1])!
        let old =
            (0..<900).map {
                HealthEvent(
                    date: now.addingTimeInterval(-Double(900 - $0) * 60), kind: .late, engine: .nano, load: quiet)
            } + [
                HealthEvent(
                    date: now.addingTimeInterval(-HealthLog.maximumAgeInDays * 86_400 - 60), kind: .hung,
                    engine: .medium, load: quiet)
            ]
        let before = old.map(\.text).joined(separator: "\n")
        try before.write(to: file, atomically: true, encoding: .utf8)
        // 負荷の計測を止めておいても、呼び出し側は待たされない
        let gate = DispatchSemaphore(value: 0)
        let log = HealthLog(
            folder, now: { [now] in now },
            measure: {
                gate.wait()
                return busy
            })
        for _ in 0..<100 { log.add(.late, .medium) }
        log.add(.crashed, .nano)
        #expect(try String(contentsOf: file, encoding: .utf8) == before)
        // 計測は、まとめた遅延の1件と停止の1件の2回だけ
        gate.signal()
        gate.signal()
        log.finish()
        let saved = HealthEvent.read(try String(contentsOf: file, encoding: .utf8))
        #expect(saved.count == HealthLog.maximumEvents)
        #expect(saved.suffix(2).map(\.kind) == [.late, .crashed])
        #expect(saved.suffix(2).map(\.engine) == [.medium, .nano])
        #expect(saved.suffix(2).map(\.load) == [busy, busy])
        #expect(saved.suffix(2).map(\.date) == [now, now])
        #expect(!saved.contains { $0.kind == .hung })
        #expect(try Data(contentsOf: file).count < 25_000)
        #expect(HealthEvent.read("壊れた\t行\n1\tlate\tnano\t1\t2\t3\n").isEmpty)
    }

    /// 実際に計測した値は、決まった範囲に収まる
    @Test func measuresThisMac() {
        let load = MacLoad.measure()
        #expect((0...100).contains(load.cpu))
        #expect((-1...100).contains(load.gpu))
        #expect([1, 2, 4].contains(load.memory))
        #expect((0...3).contains(load.heat))
    }

    /// 待ち時間の上限を過ぎて処理を進めた場合だけ数える
    @Test func countsWhatWasMissed() {
        var r = Rig("会議/かいぎ", ["かいぎ": ["会議"]])
        r.type("kaigi")
        r.key(.space)
        #expect(r.s.missed == 0)
        r = Rig("会議/かいぎ", ["かいぎ": ["会議"]])
        r.isSlow = true
        r.type("kaigi")
        r.key(.space)
        #expect(r.s.isWaiting && r.s.missed == 0)
        r.expireWait()
        #expect(r.s.missed == 1)
        // 変換結果が届いた後にタイマーが発火しても数えない
        r = Rig("会議/かいぎ", ["かいぎ": ["会議"]])
        r.isSlow = true
        r.type("kaigi")
        r.key(.space)
        r.answer()
        r.expireWait()
        #expect(r.s.missed == 0)
    }

    /// クラッシュ記録のうち、入力した文字やユーザー名を含みうる項目を診断情報に入れない
    @Test func diagnosticsLeaveOutWhatWasTyped() throws {
        let folder = folder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let typed = "ひみつの文章"
        let user = "/Users/hanako"
        let body: [String: Any] = [
            "procName": "MitsukeyEngineService", "captureTime": "2026-12-30 12:00:00 +0900", "modelCode": "Mac16,10",
            "uptime": 100, "procPath": user + "/Library/x", "parentProc": typed, "coalitionName": typed,
            "responsibleProc": typed,
            "asi": ["libsystem_c.dylib": ["Fatal error: " + typed]], "ktriageinfo": typed, "vmSummary": typed,
            "instructionByteStream": ["atPC": typed], "extMods": ["caller": typed], "reportNotes": [typed],
            "osVersion": ["train": "macOS 27.3", "build": "26C62", "releaseType": typed],
            "bundleInfo": ["CFBundleShortVersionString": "0.9", "CFBundleIdentifier": typed],
            "exception": ["type": "EXC_CRASH", "signal": "SIGABRT", "message": typed, "codes": typed],
            "termination": [
                "namespace": "SIGNAL", "code": 6, "reasons": [typed], "details": [typed], "indicator": typed,
                "byProc": typed,
            ],
            "faultingThread": 1,
            "lastExceptionBacktrace": [["imageOffset": 3, "symbol": "objc_exception_throw", "imageIndex": 0]],
            "threads": [
                ["frames": [["imageOffset": 9, "symbol": typed, "imageIndex": 0]]],
                [
                    "name": typed, "queue": typed, "threadState": ["x": [["value": 1, "description": typed]]],
                    "frames": [
                        [
                            "imageOffset": 38480, "symbol": "pthread_kill", "symbolLocation": 8, "imageIndex": 0,
                            "sourceFile": user,
                        ], ["imageOffset": 5, "imageIndex": 7],
                    ],
                ],
            ],
            "usedImages": [
                ["name": "libsystem_kernel.dylib", "uuid": "ABC", "path": user + "/lib", "CFBundleIdentifier": typed]
            ],
        ]
        let report =
            "{\"app_name\":\"\(typed)\"}\n"
            + String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
        for (name, text) in [
            ("MitsukeyEngineService-1.ips", report), ("Mitsukey-2.ips", "壊れた \(typed)"), ("Other-3.ips", report),
            ("Mitsukey-4.txt", typed),
        ] { try text.write(to: folder.appending(path: name), atomically: true, encoding: .utf8) }
        var tally = TallyBook()
        tally.add(Tally(asked: 5, answered: 4, inTime: 3, seconds: 0.5), .nano, at: Date())
        let data = Diagnostics.make(
            name: "Mitsukey", version: "0.9", engine: .nano, events: [event(.late, 3), event(.crashed, 2)],
            tally: tally, reports: folder)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("ひみつ"))
        #expect(!text.contains("hanako"))
        let all = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        // 実行中のユーザー名とホスト名は、キー（"mac" など）と重なりうるため、値だけを調べる
        func values(_ x: Any) -> [String] {
            if let d = x as? [String: Any] { return d.values.flatMap(values) }
            if let a = x as? [Any] { return a.flatMap(values) }
            return ["\(x)"]
        }
        let leaves = values(all)
        #expect(!leaves.contains { $0.contains(NSUserName()) || $0.contains(ProcessInfo.processInfo.hostName) })
        let conversions = try #require(all["conversions"] as? [String: [String: [String: Int]]])
        #expect(
            Array(conversions.keys) == ["nano"]
                && conversions["nano"]?["24h"] == [
                    "asked": 5, "answered": 4, "inTime": 3, "milliseconds": 500, "stops": 0,
                ])
        let crashes = try #require(all["crashes"] as? [[String: Any]])
        let frames = try #require(crashes.first?["frames"] as? [[String: Any]])
        #expect(
            crashes.count == 1 && (all["events"] as? [Any])?.count == 2 && frames.count == 2
                && frames[0]["symbol"] as? String == "pthread_kill"
                && frames[0]["image"] as? String == "libsystem_kernel.dylib")
        #expect((crashes[0]["exception"] as? [String: String]) == ["type": "EXC_CRASH", "signal": "SIGABRT"])
        let mac = try #require(all["mac"] as? [String: Any])
        let model = try #require(mac["model"] as? String)
        #expect(!model.isEmpty)
    }
}
