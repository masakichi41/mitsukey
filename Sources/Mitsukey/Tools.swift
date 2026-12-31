import Carbon
import Foundation
import MitsukeyCore
import MitsukeyLink

/// コマンドラインから使う機能
enum Tools {
    /// 不明な引数のまま IME として起動すると動作中の IME の接続を奪うため、使い方を表示して終了する
    /// 「-名前 値」は Cocoa の設定の上書きのため、IME として起動する
    static func run(_ arguments: [String]) -> Bool {
        let given = arguments.dropFirst()
        let names = given.enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element)
        if given.count.isMultiple(of: 2), names.allSatisfy({ $0.count > 2 && $0.hasPrefix("-") && !$0.hasPrefix("--") })
        {
            return false
        }
        switch arguments.dropFirst().first {
        case "--register": register()
        case "--check-engine":
            let count = arguments.dropFirst(2).first.map { Int($0) ?? 0 } ?? 200
            guard count > 0 else { usage() }
            checkEngine(count: count)
        case "--check-words" where arguments.count >= 3:
            checkWords(arguments[2], notification: arguments.dropFirst(3).first)
        case "--replay" where arguments.count >= 3: Replay.run(arguments[2])
        case "--soak" where arguments.count >= 5:
            soak(path: arguments[2], seconds: Double(arguments[3]) ?? 60, fault: arguments[4])
        default: usage()
        }
        return true
    }

    private static func usage() -> Never {
        print(
            "使い方: \(Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "") --register                入力ソースとして有効にする"
        )
        print("        … --check-engine [回数] | --check-words <ファイル> | --replay <場面> | --soak <ファイル> <秒> <壊し方>")
        exit(64)
    }

    // MARK: 入力ソースの登録

    private static func register() {
        let id = Bundle.main.bundleIdentifier ?? ""
        let status = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
        guard status == noErr else {
            print("登録できません(\(status))")
            exit(1)
        }
        let sources = TISCreateInputSourceList(nil, true)?.takeRetainedValue() as? [TISInputSource] ?? []
        func value(_ s: TISInputSource, _ key: CFString) -> Any? {
            TISGetInputSourceProperty(s, key).map { Unmanaged<CFTypeRef>.fromOpaque($0).takeUnretainedValue() }
        }
        let mine = sources.filter { (value($0, kTISPropertyBundleID) as? String) == id }
        // 親（入力メソッド）、子（ひらがな）の順に有効にする
        for s in mine.sorted(by: {
            value($0, kTISPropertyInputSourceIsSelectCapable) as? Bool == false
                && value($1, kTISPropertyInputSourceIsSelectCapable) as? Bool == true
        }) { TISEnableInputSource(s) }

        // 初回はシステムがユーザーに許可を求め、直後の状態は信頼できないため、一覧に載るまで待つ
        for i in 0..<120 {
            let usable = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
            // 許可の前でも、子だけは有効と報告される
            if !mine.isEmpty, usable.count(where: { (value($0, kTISPropertyBundleID) as? String) == id }) == mine.count
            {
                print("入力ソースに追加されています")
                exit(0)
            }
            if i == 4 { print("システム設定に「“Mitsukey”を有効にすることを許可しますか?」と出ていたら、「許可」を押してください(1分待ちます)") }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        }
        print("入力ソースに追加されていません。システム設定 > キーボード > 入力ソースでMitsukeyを追加してください")
        exit(1)
    }

    // MARK: 変換エンジンの確認

    /// 往復時間と、変換エンジンのクラッシュやハングからの復帰を確認する
    private static func checkEngine(count: Int) {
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
            client.start(EngineClient.Settings())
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

    // MARK: 登録語の確認

    /// macOS のアップデート後に、ユーザ辞書を読み込めるかと、変更が変換エンジンに届くかを確認する
    private static func checkWords(_ path: String, notification: String?) {
        setvbuf(stdout, nil, _IOLBF, 0)
        let client = EngineClient()
        let file = URL(fileURLWithPath: path)
        let words = notification.map { UserDictionary(file, notification: $0) } ?? UserDictionary(file)
        let now = DateFormatter()
        now.dateFormat = "HH:mm:ss.SSS"
        var settings = EngineClient.Settings()
        settings.learns = false
        words.onUpdate = {
            let list = words.words
            let count = list.count
            let read = now.string(from: Date())
            settings.words = list
            client.start(settings)
            // 依頼は順に処理されるため、応答が届いた時点で新しい語が反映されている
            client.list("よみ", left: "") { c in
                let answered = Date()
                DispatchQueue.main.async {
                    print(
                        "\(read) に読み込み \(count)語（入力中の変換にも使う語 \(list.count(where: \.isLive))） \(now.string(from: answered)) 変換エンジンに\(c == nil ? "未反映" : "反映")"
                    )
                }
            }
        }
        client.start(settings)
        words.open()
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            if words.words.isEmpty { print("30秒たっても読めないか、1語も登録されていません") }
        }
        RunLoop.main.run()
    }

    // MARK: 連続入力のテスト

    /// 文章を入力し続け、文字の欠落とキー入力の遅延がないかを確認する
    /// fault は none、kill（変換エンジンを12秒ごとに強制終了）、stop（12秒ごとに停止）
    private static func soak(path: String, seconds: Double, fault: String) {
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
        var settings = EngineClient.Settings()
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
