import Foundation
import MitsukeyLink
import Testing

/// アップデートの処理のうち、IME 本体、アップデータ、設定アプリが共有するもの
@Suite struct UpdatesTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func checksOnceADay() {
        #expect(Updates.isDue(nil, now: now))
        #expect(!Updates.isDue(now.addingTimeInterval(-86_000), now: now))
        #expect(Updates.isDue(now.addingTimeInterval(-86_400), now: now))
        // 時計が戻った場合に、未来の日付のまま止まらない
        #expect(Updates.isDue(now.addingTimeInterval(60), now: now))
    }

    /// 公開鍵か URL の無いビルドでは確認しない
    @Test func needsTheKeyAndThePlace() {
        #expect(!Updates.isAvailable(nil))
        #expect(!Updates.isAvailable(["SUFeedURL": "https://example.com/a.xml"]))
        #expect(!Updates.isAvailable(["SUFeedURL": "https://example.com/a.xml", "SUPublicEDKey": ""]))
        #expect(Updates.isAvailable(["SUFeedURL": "https://example.com/a.xml", "SUPublicEDKey": "key"]))
    }

    /// 同じ状態は、常に同じ文字列になる
    @Test func statusSurvivesTheTrip() {
        let latest = UpdateStatus(.latest, date: now)
        let ready = UpdateStatus(.ready, version: "0.9.1", notes: URL(string: "https://example.com/v0.9.1"), date: now)
        for s in [latest, ready] { #expect(UpdateStatus(rawValue: s.rawValue) == s) }
        // キーの順序を固定しているため、保存済みの値と文字列のまま比べられる
        #expect(latest.rawValue == #"{"date":821692800,"state":"latest"}"#)
        #expect(
            ready.rawValue
                == #"{"date":821692800,"notes":"https:\/\/example.com\/v0.9.1","state":"ready","version":"0.9.1"}"#)
        #expect(UpdateStatus(rawValue: "") == nil)
        #expect(UpdateStatus(rawValue: "{\"state\":\"知らない\",\"date\":0}") == nil)
    }

    /// アップデート後は最新とみなす（バージョンは数値で比べる）
    @Test func seenFromTheRunningVersion() {
        let ready = UpdateStatus(.ready, version: "0.9.10", date: now)
        #expect(ready.seen(from: "0.9.9", now: now) == ready)
        #expect(ready.seen(from: "0.9.10", now: now).state == .latest)
        #expect(ready.seen(from: "0.10.0", now: now).state == .latest)
    }

    /// 置き換えが途中で止まったまま「インストール中」を表示し続けない
    @Test func forgetsWhatNeverFinished() {
        let ready = UpdateStatus(.ready, version: "0.9.1", date: now)
        #expect(ready.seen(from: "0.9.0", now: now.addingTimeInterval(60)).state == .ready)
        #expect(ready.seen(from: "0.9.0", now: now.addingTimeInterval(4000)).state == .available)
    }

    /// 置き換えると次のキー入力が乱れるため、入力の途中では終了しない
    @Test func leavesWhenItDoesNotShow() {
        func may(
            _ r: Updates.Reason, selected: Bool = true, composing: Bool = false, secondsSinceKeyDown: Double = 200
        ) -> Bool {
            Updates.mayLeave(
                for: r, isSelected: selected, isComposing: composing, secondsSinceKeyDown: secondsSinceKeyDown)
        }
        #expect(may(.asked, secondsSinceKeyDown: 3))
        #expect(!may(.asked, secondsSinceKeyDown: 2))
        #expect(may(.replaced))
        #expect(!may(.replaced, secondsSinceKeyDown: 100))
        #expect(may(.replaced, selected: false, secondsSinceKeyDown: 3))
        #expect(!may(.replaced, selected: false, secondsSinceKeyDown: 2))
        // 変換中の文は、どの場合も失わない
        for r in [Updates.Reason.replaced, .asked] {
            #expect(!may(r, composing: true), "\(r)")
            #expect(!may(r, selected: false, composing: true), "\(r)")
        }
    }

    @Test func errandSurvivesTheTrip() {
        #expect(Errand(Errand.requestExit.event) == .requestExit)
    }
}
