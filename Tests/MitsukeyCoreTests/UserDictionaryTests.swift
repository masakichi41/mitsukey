import Foundation
import SQLite3
import Testing
import notify

@testable import MitsukeyCore

/// システムのユーザ辞書と同じ形式の、テスト用の DB
private final class Store {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mitsukey-words-\(UUID().uuidString)")
    var file: URL { folder.appendingPathComponent("TextReplacements.db") }
    private var db: OpaquePointer?
    private var time = 0

    init(_ words: [(String, String)] = [], table: String = "ZTEXTREPLACEMENTENTRY") {
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        sqlite3_open(file.path, &db)
        run("PRAGMA journal_mode = WAL")
        run(
            "CREATE TABLE \(table) (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZNEEDSSAVETOCLOUD INTEGER, ZWASDELETED INTEGER, ZTIMESTAMP TIMESTAMP, ZPHRASE VARCHAR, ZSHORTCUT VARCHAR, ZUNIQUENAME VARCHAR, ZREMOTERECORDINFO BLOB)"
        )
        words.forEach { add($0.0, $0.1) }
    }
    deinit {
        sqlite3_close(db)
        try? FileManager.default.removeItem(at: folder)
    }

    func run(_ sql: String) {
        let rc = sqlite3_exec(db, sql, nil, nil, nil)
        precondition(rc == SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }
    func add(_ reading: String, _ surface: String, deleted: Bool = false) {
        time += 1
        run(
            "INSERT INTO ZTEXTREPLACEMENTENTRY (ZWASDELETED, ZTIMESTAMP, ZSHORTCUT, ZPHRASE) VALUES (\(deleted ? 1 : 0), \(time), '\(reading)', '\(surface)')"
        )
    }
    func close() {
        sqlite3_close(db)
        db = nil
    }
    var contents: [String: Data] {
        Dictionary(
            uniqueKeysWithValues: try! FileManager.default.contentsOfDirectory(atPath: folder.path).map {
                ($0, try! Data(contentsOf: folder.appendingPathComponent($0)))
            })
    }
}

private func texts(_ words: [UserWord]?) -> [String]? { words?.map { "\($0.reading)/\($0.surface)" } }

@Suite(.timeLimit(.minutes(2))) struct ReadingUserDictionary {
    /// 新しい順に並べ、入力できない読みを除き、カタカナと大文字の読みは入力時の形にそろえる
    @Test func readsWhatCanBeTyped() {
        let s = Store([
            ("よろ", "よろしくお願いします"), ("ミツメ", "Mitsume"), ("0120", "電話"), ("a1", "番号"), ("GH", "GitHub"),
            ("じゅうしょ", "東京都\n千代田区"), ("・・・", "…"), ("@@", "me@example.com"), ("みつめ", "Mitsume"),
        ])
        s.add("けした", "消した", deleted: true)
        #expect(
            texts(try? UserDictionary.read(s.file)) == [
                "みつめ/Mitsume", "＠＠/me@example.com", "・・・/…", "じゅうしょ/東京都\n千代田区", "gh/GitHub", "0120/電話", "よろ/よろしくお願いします",
            ])
        s.run("DELETE FROM ZTEXTREPLACEMENTENTRY")
        #expect((try? UserDictionary.read(s.file)) == [])
    }

    /// 書き込み中でも待たずに、コミット済みの分だけを読む
    @Test func readsWhileWriting() {
        let s = Store([("あ", "亜")])
        s.run("BEGIN IMMEDIATE")
        s.add("い", "位")
        #expect(texts(try? UserDictionary.read(s.file)) == ["あ/亜"])
        s.run("COMMIT")
        #expect(texts(try? UserDictionary.read(s.file)) == ["い/位", "あ/亜"])
    }

    /// 読み取りで、どのファイルも変更や作成をしないこと
    @Test func neverWrites() throws {
        let s = Store([("あ", "亜")])
        s.close()
        let closed = s.contents
        #expect((try? UserDictionary.read(s.file))?.count == 1 && s.contents == closed)
        // システムのデーモンが開いたまま書き込んだ状態
        // 同じプロセスの接続どうしは -shm を共有するため、別のプロセスに書き込ませる
        let writer = Process()
        let input = Pipe()
        let output = Pipe()
        writer.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        writer.arguments = [s.file.path]
        writer.standardInput = input
        writer.standardOutput = output
        try writer.run()
        // 応答が無い場合に、読み取りで止まったままにしない
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) { if writer.isRunning { writer.terminate() } }
        input.fileHandleForWriting.write(
            Data(
                "INSERT INTO ZTEXTREPLACEMENTENTRY (ZWASDELETED, ZTIMESTAMP, ZSHORTCUT, ZPHRASE) VALUES (0, 9, 'い', '位'); SELECT 'ok';\n"
                    .utf8))
        #expect(String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).contains("ok"))
        let open = s.contents
        #expect(texts(try? UserDictionary.read(s.file)) == ["い/位", "あ/亜"] && s.contents == open)
        try input.fileHandleForWriting.close()
        writer.waitUntilExit()
        // バックアップから復元した場合のように、-wal と -shm が無い状態
        let alone = Store([("い", "位")])
        alone.run("PRAGMA wal_checkpoint(TRUNCATE)")
        alone.close()
        for f in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: alone.file.path + f) }
        let before = alone.contents
        #expect((try? UserDictionary.read(alone.file))?.count == 1 && alone.contents == before && before.count == 1)
    }

    /// クラッシュせずに理由を返し、0件の場合は読み取りの失敗と区別する（root
    /// は権限の無いファイルも読める）
    @Test(.enabled(if: getuid() != 0)) func tellsWhyItCannotRead() {
        func failure(_ f: URL) -> DictionaryStatus.Failure? {
            if case .failure(let e) = UserDictionary.count(f) { e } else { nil }
        }
        let other = Store(table: "ZSOMETHINGELSE")
        let empty = Store()
        let some = Store([("あ", "亜"), ("a1", "使えない読み")])
        withExtendedLifetime((other, empty, some)) {
            #expect(
                failure(URL(fileURLWithPath: "/nonexistent/TextReplacements.db")) == .missing
                    && failure(other.file) == .wrongShape)
            #expect(UserDictionary.count(empty.file) == .success(0) && UserDictionary.count(some.file) == .success(1))
        }
        let locked = Store([("あ", "亜")])
        locked.close()
        chmod(locked.file.path, 0)
        #expect(failure(locked.file) == .unreadable)
        let garbage = Data((0..<9000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        for data in [Data(), garbage] {
            let s = Store([("あ", "亜")])
            s.close()
            try! data.write(to: s.file)
            #expect(failure(s.file) == .wrongShape)
        }
    }

    /// 入力途中の変換に出すのは、表記が読みの1.6倍以下の語と、つづりで入力する語
    @Test(arguments: [
        ("かぶしき", "株式会社", true), ("やじるし", "→", true), ("こと", "こと", true), ("かいしゃ", "株式会社山田", true),
        ("かいしゃ", "株式会社山田屋", false),
        ("よろ", "よろしくお願いします", false), ("か", "課", false), ("addr", "東京都千代田区一丁目1番地", true),
    ])
    func longWordsWait(_ reading: String, _ surface: String, _ isLive: Bool) {
        #expect(UserWord(reading, surface)!.isLive == isLive)
    }

    /// 入力途中に出すかどうかの境界は、Apple の日本語入力に合わせる（読みと表記の文字数の組）
    @Test func boundaryMatchesApple() {
        let seen = [(6, 8), (9, 14)]
        let hidden = [
            (4, 5), (7, 9), (6, 10), (4, 7), (6, 11), (5, 10), (9, 19), (6, 16), (6, 20), (7, 28), (7, 29), (5, 22),
            (3, 14), (4, 19), (7, 37), (5, 27), (2, 11),
            (3, 18), (3, 18), (9, 59), (4, 28), (4, 29), (4, 33), (3, 25), (9, 109), (4, 83),
        ]
        func isLive(_ n: (Int, Int)) -> Bool {
            UserWord(String(repeating: "あ", count: n.0), String(repeating: "漢", count: n.1))!.isLive
        }
        #expect(seen.allSatisfy(isLive))
        // 文字数の比だけでは Apple と一致しない2語
        #expect(hidden.filter(isLive).map { [$0.0, $0.1] } == [[4, 5], [7, 9]])
    }
}

/// ほかのテストやシステムの通知と混ざらないよう、通知名は毎回変える
@Suite(.timeLimit(.minutes(2))) @MainActor struct WatchingUserDictionary {
    private func wait(_ done: () -> Bool) async {
        for _ in 0..<2000 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func rereadsWhenTold() async {
        let s = Store([("あい", "藍")])
        let name = "dev.masakichi41.mitsukey.test.\(UUID().uuidString)"
        let d = UserDictionary(s.file, notification: name, delay: 0.05)
        var seen: [[String]] = []
        d.onUpdate = { seen.append(texts(d.words)!) }
        d.open()
        await wait { seen.count == 1 }
        #expect(seen == [["あい/藍"]])

        // 内容が同じなら通知しない
        notify_post(name)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(seen.count == 1)
        s.add("うえ", "↑")
        notify_post(name)
        await wait { seen.count == 2 }
        s.run("UPDATE ZTEXTREPLACEMENTENTRY SET ZPHRASE = '愛' WHERE ZSHORTCUT = 'あい'")
        notify_post(name)
        await wait { seen.count == 3 }
        s.run("UPDATE ZTEXTREPLACEMENTENTRY SET ZWASDELETED = 1 WHERE ZSHORTCUT = 'うえ'")
        notify_post(name)
        await wait { seen.count == 4 }
        #expect(seen.dropFirst() == [["うえ/↑", "あい/藍"], ["うえ/↑", "あい/愛"], ["あい/愛"]])
        // 続けて届いた通知は、まとめて読み込む
        for i in 0..<20 {
            s.add("まとめて", "\(i)")
            notify_post(name)
        }
        await wait { d.words.count == 21 }
        #expect(d.words.count == 21 && seen.count < 20)
    }

    /// 読めなくなっても件数と時刻は残り、retry() で読み直す
    @Test func notesWhetherItCouldRead() async throws {
        let s = Store([("あい", "藍"), ("うえ", "上")])
        let name = "dev.masakichi41.mitsukey.test.\(UUID().uuidString)"
        let away = s.folder.appendingPathComponent("away")
        let d = UserDictionary(s.file, notification: name, delay: 0.02)
        var seen: [DictionaryStatus] = []
        d.onStatusChange = { seen.append($0) }
        d.open()
        await wait { seen.count == 1 }
        let read = try #require(seen.last?.read)
        #expect(seen.last == DictionaryStatus(count: 2, read: read) && read.timeIntervalSinceNow > -60)
        try FileManager.default.moveItem(at: s.file, to: away)
        notify_post(name)
        await wait { seen.last?.failure != nil }
        #expect(seen.last == DictionaryStatus(count: 2, read: read, failure: .missing) && d.words.count == 2)
        // 自動の再試行が終わった後も、retry() では読み直す
        await wait { seen.count(where: { $0.failure != nil }) >= 7 }
        try FileManager.default.moveItem(at: away, to: s.file)
        try await Task.sleep(for: .milliseconds(100))
        #expect(seen.last?.failure == .missing)
        d.retry()
        await wait { seen.last?.failure == nil }
        #expect(seen.last?.count == 2 && seen.last!.read! > read)
        // 保存する値に、登録語の内容を含めない
        for x in [seen[0], seen[1], DictionaryStatus()] {
            #expect(DictionaryStatus(rawValue: x.rawValue) == x && !x.rawValue.contains("藍"))
        }
    }

    /// 自動の再試行を待っている間も、retry() ですぐに読み直す
    @Test func retriesWithoutWaiting() async throws {
        let s = Store([("あい", "藍")])
        let name = "dev.masakichi41.mitsukey.test.\(UUID().uuidString)"
        let away = s.folder.appendingPathComponent("away")
        try FileManager.default.moveItem(at: s.file, to: away)
        // 1回目の再試行は60秒後
        let d = UserDictionary(s.file, notification: name, delay: 30)
        var seen: [DictionaryStatus] = []
        d.onStatusChange = { seen.append($0) }
        d.open()
        await wait { seen.count == 1 }
        #expect(seen.last?.failure == .missing)
        try FileManager.default.moveItem(at: away, to: s.file)
        d.retry()
        await wait { d.words.count == 1 }
        #expect(texts(d.words) == ["あい/藍"] && seen.count == 2)
    }

    /// 読めない間は以前の語を保ち、読めるようになったら通知が無くても読み直す
    @Test func keepsWordsWhenUnreadable() async throws {
        let s = Store([("あい", "藍")])
        let name = "dev.masakichi41.mitsukey.test.\(UUID().uuidString)"
        let away = s.folder.appendingPathComponent("away")
        try FileManager.default.moveItem(at: s.file, to: away)
        let d = UserDictionary(s.file, notification: name, delay: 0.05)
        var count = 0
        d.onUpdate = { count += 1 }
        d.open()
        // 負荷が高いと Task.sleep が遅れ、その間に再試行が終わってしまうため、タイマーで戻す
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            #expect(d.words.isEmpty && count == 0)
            try! FileManager.default.moveItem(at: away, to: s.file)
        }
        await wait { count == 1 }
        #expect(texts(d.words) == ["あい/藍"])
        try FileManager.default.moveItem(at: s.file, to: away)
        notify_post(name)
        try await Task.sleep(for: .milliseconds(200))
        #expect(texts(d.words) == ["あい/藍"] && count == 1)
    }
}

/// 登録語の表示は Apple の日本語入力に合わせる
@Suite struct RegisteredWords {
    private func rig(_ sentence: String, _ lists: [String: [String]], _ words: (String, String)...) -> Rig {
        var r = Rig(sentence, lists)
        r.s.options.use(words.map { UserWord($0.0, $0.1)! })
        return r
    }

    /// 登録語をオフにした場合は未登録と同じで、予測にも出さない
    @Test func hiddenWordsDoNotAppear() {
        var r = rig("明日/あした の 会議/かいぎ", [:], ("よろ", "よろしくお願いします"), ("かいぎ", "会議"), ("mtkk", "Mitsukey"))
        var plain = Session.Options()
        plain.use([])
        let all = [UserWord("よろ", "よろしくお願いします")!, UserWord("かいぎ", "会議")!, UserWord("mtkk", "Mitsukey")!]
        r.s.options.use(all, hides: true)
        #expect(
            r.s.options.registered == plain.registered && r.s.options.listed == plain.listed
                && r.s.options.latinWords == plain.latinWords)
        func past(_ script: String) -> Phrases {
            var p = Phrases()
            p.add(Rig.words(script).map { Learned($0.surface, $0.reading, isChosen: false) })
            return p
        }
        for (script, isShown) in [
            ("明日/あした の 会議/かいぎ に 出る/でる", false), ("明日/あした の Mitsukey/mtっk を 使う/つかう", false),
            ("明日/あした の 会議/はなしあい に 出る/でる", true),
        ] {
            let typed = "あしたの"
            #expect(
                past(script).continuing(typed, limit: 2, without: r.s.options.hidden).isEmpty == !isShown, "\(script)")
            #expect(!past(script).continuing(typed, limit: 2).isEmpty)
        }
        r.s.options.use(all)
        #expect(r.s.options.hidden.isEmpty && r.s.options.registered.count == 3)
    }

    /// 長い語は停止時に先頭に出し、1回目のスペースで選べる（前の文節は範囲に含めない）
    @Test func longWordIsFirstAfterPause() {
        var r = rig("今日/きょう は 夜露/よろ", ["よろ": ["よろしくお願いします", "夜露", "丁"], "きょうはよろ": ["京は夜露"]], ("よろ", "よろしくお願いします"))
        r.type("kyouhayoro")
        #expect(r.shown == "今日は夜露")
        r.pause()
        #expect(r.shown == "今日は夜露" && r.rows == ["よろしくお願いします"] && r.s.popup?.offset == 3)
        r.key(.space)
        #expect(r.shown == "今日は|[よろしくお願いします]")
        r.key(.enter)
        r.key(.enter)
        #expect(r.inserted == ["今日はよろしくお願いします"])
        // 停止せずにスペースを押した場合も同じ（かなのまま表示中の場合も含む）
        for probability in [1.0, 0.1] {
            var q = rig("今日/きょう は 夜露/よろ", ["よろ": ["よろしくお願いします", "夜露", "丁"]], ("よろ", "よろしくお願いします"))
            q.probability = probability
            q.type("kyouhayoro")
            q.key(.space)
            #expect(q.shown == "今日は|[よろしくお願いします]")
        }
    }

    /// 読みが複数の文節に分かれて変換されていても、先頭から出す
    @Test func longWordSpansClauses() {
        var r = rig("木/き の 上/うえ に 居る/いる", ["きのうえにいる": ["木の上に居る猫のように静かな人々"]], ("きのうえにいる", "木の上に居る猫のように静かな人々"))
        r.type("kinoueniiru")
        r.pause()
        #expect(r.rows == ["木の上に居る猫のように静かな人々"] && r.s.popup?.offset == 0)
        r.key(.space)
        #expect(r.shown == "[木の上に居る猫のように静かな人々]")
        // 書き出しが「木の」のかな表記に見える登録語も出す
        r = rig("木/き の 上/うえ に 居る/いる", ["きのうえにいる": ["きのう、家にいるとお伝えした件です。", "木上に居る"]], ("きのうえにいる", "きのう、家にいるとお伝えした件です。"))
        r.type("kinoueniiru")
        r.pause()
        #expect(r.rows.first == "きのう、家にいるとお伝えした件です。")
        // 入力途中の変換に出す語でも、読みの入力が終わるまで先頭の文節を確定しない
        r = rig("木/き の 上/うえ に 居る猫/いるねこ", [:], ("きのうえにいるねこ", "木上猫"))
        r.type("kinoueniiruneko")
        #expect(r.s.reading == "きのうえにいるねこ" && r.inserted.isEmpty)
        r.sentence = Rig.words("木上猫/きのうえにいるねこ は")
        r.type("ha")
        #expect(r.shown == "木上猫は")
    }

    /// 改行は変換中も保ち、候補には1行目だけを表示し、文脈には最後の行だけを使う
    @Test func wordWithLineBreaks() {
        let address = "東京都千代田区\n一丁目"
        var r = rig("住所/じゅうしょ", ["じゅうしょ": [address, "住所"]], ("じゅうしょ", address))
        r.type("juusho")
        r.pause()
        r.key(.space)
        #expect(r.shown == "[\(address)]" && r.s.popup?.rows.map(\.label).contains("東京都千代田区") == true)
        r.type("ha")
        #expect(r.shown == address + "は")
        r.eisu()
        #expect(r.inserted == [address + "は"] && r.s.context == "一丁目は")
        #expect(Choice("\n空行の後", "よみ").label == "空行の後" && Choice("\n", "よみ").label == "")
    }

    /// 数字の読みは、入力中は数字のままで、スペースで変換する
    @Test func digitReading() {
        var r = rig("1/1", ["1234": ["taro@example.com", "1234"]], ("1234", "taro@example.com"))
        r.type("1234")
        #expect(r.shown == "1234")
        r.pause()
        r.key(.space)
        #expect(r.shown == "[taro@example.com]")
        r.eisu()
        #expect(r.inserted == ["taro@example.com"])
        #expect(UserWord("1234", "東京")?.isLive == false && UserWord("a1", "番号") == nil && UserWord("１２", "番号") == nil)
    }

    /// つづりで登録した語は、英字を含まなくてもスペースで変換する
    @Test func spelledReading() {
        for (words, expected) in [([], "[addr]"), ([UserWord("addr", "東京都千代田区")!], "[東京都千代田区]")] {
            var r = Rig()
            r.s.options.use(words)
            r.keyWords["addr"] = [KeyWord("東京都千代田区", keys: "addr")]
            r.type("addr")
            r.pause()
            #expect(r.shown == "あっdr")
            r.key(.space)
            #expect(r.shown == expected)
        }
    }

    @Test func wordsChangeWhileTyping() {
        var r = rig("今日/きょう は よろ しい", ["よろ": ["よろしくお願いします"]])
        r.type("kyouhayoro")
        r.s.options.use([UserWord("よろ", "よろしくお願いします")!])
        #expect(r.shown == "今日はよろ")
        r.pause()
        #expect(r.rows.first == "よろしくお願いします")
        r.s.options.use([])
        r.type("sii")
        #expect(r.s.preedit.text == "今日はよろしい")
    }
}
