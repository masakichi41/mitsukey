import Foundation
import MitsukeyCore
import MitsukeyLink

// 使い方: Mitsukey.app/Contents/MacOS/Mitsukey --check-engine [回数]
//
// 変換エンジン（XPC サービス）を起動して次を確認し、すべて通れば 0 で終了する
// - 変換の往復時間（回数の既定は 200 で、中央値、95%、最大を表示する）
// - 候補を続けて求めても落ちないこと
// - 異常終了、強制終了、停止のそれぞれから、25秒以内に変換できる状態へ戻ること
// 変換モデルが必要で、scripts/release.sh が配布物の動作確認に使う
extension Tools {
    /// 往復時間と、変換エンジンのクラッシュやハングからの復帰を確認する
    static func checkEngine(count: Int) {
        let client = EngineClient()
        let start = Date()
        func since() -> String { String(format: "%6.2f秒", -start.timeIntervalSinceNow) }

        func convert(_ reading: String) async -> (surface: String?, ms: Double) {
            let t = DispatchTime.now().uptimeNanoseconds
            let c: Conversion? = await withCheckedContinuation { k in
                client.convert(reading, left: "", isAhead: false) { k.resume(returning: $0) }
            }
            return (c?.candidates.first?.surface, Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)
        }

        func recover(_ what: String) async -> Bool {
            let t = Date()
            while -t.timeIntervalSinceNow < 25 {
                if client.isReady, let s = await convert("きょうはこうえんにいく").surface {
                    print(since(), what, String(format: "%.2f秒で復帰", -t.timeIntervalSinceNow), s)
                    return true
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
            print(since(), what, "復帰しない")
            return false
        }

        Task {
            client.start(EngineClient.Configuration())
            var ok = await recover("起動")
            var times: [Double] = []
            let text = Array("きょうはいいてんきなのでともだちとこうえんであそぶ")
            for i in 0..<count { times.append(await convert(String(text.prefix(2 + i % (text.count - 1)))).ms) }
            times.sort()
            print(
                since(),
                String(
                    format: "変換の往復 %d回 中央値 %.1f 95%% %.1f 最大 %.1f ms", count, times[count / 2], times[count * 95 / 100],
                    times.last!))
            // 候補の連続取得時に計算結果の再利用に失敗して落ちる不具合の再発検知（engine/edit.py）
            for _ in 0..<2 {
                let c: [Choice]? = await withCheckedContinuation { k in
                    client.list("でぷろいして", left: "") { k.resume(returning: $0) }
                }
                if c?.isEmpty != false {
                    print(since(), "候補を続けて求められない")
                    ok = false
                }
            }
            // 起動から10秒未満で終了したプロセスはシステムが再起動を遅らせるため、間隔を空ける
            for (what, stop) in [
                ("異常終了から", { client.test(.crash) }), ("強制終了から", { kill(client.pid, SIGKILL) }),
                ("固まった状態から", { kill(client.pid, SIGSTOP) }),
            ] as [(String, () -> Void)] {
                try? await Task.sleep(for: .seconds(10.5))
                stop()
                ok = await recover(what) && ok
            }
            print(since(), ok ? "すべて復帰した" : "失敗")
            exit(ok ? 0 : 1)
        }
        dispatchMain()
    }
}
