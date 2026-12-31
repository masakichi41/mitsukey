import Foundation
import MitsukeyCore
import MitsukeyLink

// 使い方: Mitsukey.app/Contents/MacOS/Mitsukey --soak <ファイル> <秒> <壊し方>
//
// ファイルの各行（タブ区切りの場合は最初の列）をローマ字のキー入力として打ち続け、
// ときどき候補の選択や文節の操作を挟んで確定する
// 終了時に、欠けた文の数、打鍵の処理時間、変換の集計を表示し、欠けた文があれば 1 で終了する
// 画面は使わず、変換学習もしない
extension Tools {
    /// 文章を入力し続け、文字の欠落とキー入力の遅延がないかを確認する
    /// fault は none、kill（変換エンジンを12秒ごとに強制終了）、stop（12秒ごとに停止）
    static func soak(path: String, seconds: Double, fault: String) {
        let lines = ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n").compactMap {
            $0.split(separator: "\t").first.map(String.init)
        }
        guard !lines.isEmpty else {
            print("文章がありません")
            exit(2)
        }
        let tally = TallyLog(FileManager.default.temporaryDirectory.appending(path: "mitsukey-soak-\(UUID())"))
        let engine = EngineClient(tally: tally)
        let composer = Composer(engine: engine, phrases: PhraseStore())
        var settings = EngineClient.Configuration()
        settings.learns = false
        engine.start(settings)
        composer.configure(options: Session.Options(), weights: EngineKind.nano.weights)
        // 候補を選ぶ操作で、読みは変わらないため入力した文字と比較できる
        let moves: [Key] = [.space, .space, .shiftSpace, .left, .right, .down, .up, .shiftLeft, .shiftRight, .enter]
        var readings = ""
        var inserted = 0
        var keys = 0
        var lost = 0
        var slowest = 0.0
        var slowCommit = 0.0
        var times: [Double] = []
        var longest = 0
        var converted = 0
        var sentences = 0
        composer.learn = { words, _ in readings += words.map(\.reading).joined() }
        composer.insert = {
            inserted += $0.count
            converted += $0.unicodeScalars.contains { $0.properties.isIdeographic } ? 1 : 0
        }
        composer.update = { longest = max(longest, composer.session.preedit.text.count) }

        Task {
            let start = Date()
            var nextFault = 6.0
            var line = 0
            while -start.timeIntervalSinceNow < seconds {
                let text = lines[line % lines.count]
                line += 1
                var typed = RomajiBuffer()
                readings = ""
                for (i, c) in text.enumerated() {
                    if fault != "none", -start.timeIntervalSinceNow > nextFault, engine.pid > 0 {
                        nextFault += 12
                        kill(engine.pid, fault == "kill" ? SIGKILL : SIGSTOP)
                    }
                    @MainActor func press(_ key: Key) {
                        let t = DispatchTime.now().uptimeNanoseconds
                        _ = composer.handle(key)
                        times.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)
                        keys += 1
                    }
                    press(.char(c))
                    typed.insert(c)
                    try? await Task.sleep(for: .milliseconds(12))
                    if typed.pending.isEmpty, i % 17 == 16 {
                        for _ in 0..<Int.random(in: 1...3) where !composer.session.isEmpty {
                            press(moves.randomElement()!)
                            try? await Task.sleep(for: .milliseconds(12))
                        }
                    }
                }
                typed.flush()
                let t = Date()
                composer.commit()
                slowCommit = max(slowCommit, -t.timeIntervalSinceNow * 1000)
                sentences += 1
                // 英単語は入力した英字のまま学習されるため、かなとは比較できない
                if readings != typed.kana, !readings.contains(where: { $0.isASCII && $0.isLetter }) {
                    lost += 1
                    print("欠けた文\n  打った \(typed.kana)\n  確定した \(readings)")
                }
                await Task.yield()
            }
            guard !times.isEmpty else {
                print("1打も入力していません（秒数を確認してください）")
                exit(2)
            }
            times.sort()
            slowest = times.last ?? 0
            print(
                String(
                    format:
                        "%@: %d打 %d文 欠けた文 %d  漢字を含む確定 %d回  打鍵の処理 中央値%.2f 99%%%.2f 最大%.1f ms  英数の確定 最大%.0f ms  未確定の長さ 最大%d字",
                    fault, keys, sentences, lost, converted, times[times.count / 2], times[times.count * 99 / 100],
                    slowest, slowCommit, longest))
            let t = tally.total.sum(.nano, hours: nil)
            print(
                String(
                    format: "数えた変換 %d回  返った %d回  0.3秒以内 %d回(%.1f%%)  平均 %.0f ms  止まった %d回", t.asked, t.answered,
                    t.inTime, (t.rate ?? 0) * 100, (t.average ?? 0) * 1000, t.stops))
            exit(lost == 0 ? 0 : 1)
        }
        RunLoop.main.run()
    }
}
