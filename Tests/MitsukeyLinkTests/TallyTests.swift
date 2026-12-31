import Foundation
import MitsukeyTestSupport
import Testing

@testable import MitsukeyLink

/// 変換の回数と速さの集計
@Suite struct TallyTests {
    /// フォルダは TallyLog が作る
    private let temp = TempFolder(create: false)
    /// 時刻（ミリ秒）を指定して、依頼と応答を記録する
    private struct Clock {
        var waits = TallyWaits(), sum = Tally()
        mutating func ask(_ ms: Int, _ lane: TallyWaits.Lane = .kana) -> Int {
            let (id, missed) = waits.ask(lane, .nano, now: UInt64(ms) * 1_000_000)
            if missed != nil { sum += Tally(asked: 1) }
            return id
        }
        mutating func answer(_ id: Int, _ ms: Int, _ lane: TallyWaits.Lane = .kana, isAnswered: Bool = true) {
            if let t = waits.answer(lane, id, isAnswered: isAnswered, now: UInt64(ms) * 1_000_000) { sum += t.1 }
        }
    }

    /// 0.3秒以内の応答を間に合ったとみなし、平均には遅れた応答も含める（応答なしは除く）
    @Test func countsWhatCameInTime() {
        var c = Clock()
        c.answer(c.ask(0), 20)
        c.answer(c.ask(1000), 1300)
        c.answer(c.ask(2000), 2480)
        c.answer(c.ask(3000), 3001, isAnswered: false)
        #expect(c.sum.asked == 4)
        #expect(c.sum.answered == 3)
        #expect(c.sum.inTime == 2)
        #expect(c.sum.rate == 0.5 && abs(c.sum.average! - 0.8 / 3) < 0.0001)
        #expect(Tally().rate == nil)
        #expect(Tally().average == nil)
    }

    /// 次のキー入力で不要になった依頼は数えない（速く入力するほど悪い値になるのを防ぐ）
    @Test func leavesOutWhatWasOvertaken() {
        var c = Clock()
        var ids: [Int] = []
        // 0.06秒ごとの入力に変換が0.1秒かかり、待機中に古くなった依頼は変換エンジンが飛ばす
        for i in 0..<20 {
            ids.append(c.ask(i * 60))
            if i % 2 == 1 {
                c.answer(ids[i - 1], i * 60 + 40)
            } else if i > 1 {
                c.answer(ids[i - 1], i * 60 + 5, isAnswered: false)
            }
        }
        #expect(c.sum == Tally())
        c.answer(ids[19], 19 * 60 + 100)
        #expect(c.sum.asked == 1)
        #expect(c.sum.inTime == 1)
    }

    /// 変換エンジンの応答が無いまま入力を続けた場合は、間に合わなかったとみなす
    @Test func noticesAHangWhileTyping() {
        var c = Clock()
        for i in 0..<20 { _ = c.ask(i * 100) }
        #expect(c.sum == Tally(asked: 17), "\(c.sum)")
        // 応答が再開した後は、間に合わなかったとみなさない
        let id = c.ask(2000)
        c.answer(id, 2020)
        for i in 0..<5 { c.answer(c.ask(2100 + i * 100), 2120 + i * 100) }
        #expect(c.sum.asked == 24, "\(c.sum)")
        #expect(c.sum.inTime == 6, "\(c.sum)")
    }

    /// 同じキー入力で送る2種類の依頼は、互いを不要にしない
    @Test func keepsLanesApart() {
        var c = Clock()
        let a = c.ask(0)
        let b = c.ask(0, .keys)
        c.answer(a, 30)
        c.answer(b, 40, .keys)
        #expect(c.sum.asked == 2)
        #expect(c.sum.inTime == 2)
    }

    @Test func showsNumbers() {
        let empty = Tally()
        #expect(empty.averageText == nil)
        #expect(empty.rateText == nil)
        #expect(empty.stopsText == nil)
        #expect(!empty.isLow)
        let good = Tally(asked: 1000, answered: 1000, inTime: 1000, seconds: 18.4)
        #expect(good.averageText == "18ミリ秒")
        #expect(good.rateText == "100%")
        #expect(good.stopsText == "0回")
        #expect(!good.isLow)
        // 1回でも遅れたら、四捨五入で 100% にしない
        #expect(Tally(asked: 100_000, answered: 100_000, inTime: 99_999).rateText == "99.9%")
        let bad = Tally(asked: 1000, answered: 980, inTime: 974, seconds: 45, stops: 1)
        #expect(bad.rateText == "97.4%")
        #expect(bad.stopsText == "1回")
        #expect(bad.isLow)
    }

    /// 8日より古い時間別の記録は削除するが、全体の合計には残す
    @Test func sumsByTime() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var book = TallyBook()
        let one = Tally(asked: 1, answered: 1, inTime: 1, seconds: 0.02)
        for hours in [0, 5, 23, 24, 100, 167, 168, 300] {
            book.add(one, .nano, at: now.addingTimeInterval(Double(-hours) * 3600))
        }
        book.add(Tally(stops: 1), .medium, at: now)
        func asked(_ hours: Int?) -> Int { book.sum(.nano, hours: hours, now: now).asked }
        #expect(asked(24) == 3)
        #expect(asked(7 * 24) == 6)
        #expect(asked(nil) == 8)
        #expect(book.sum(.medium, hours: 24, now: now) == Tally(stops: 1))
        book.prune(now: now)
        #expect(asked(7 * 24) == 6)
        #expect(asked(nil) == 8)
        #expect(book.text.split(separator: "\n").count == 7 + 1 + 2)
        // 時計が戻った場合、未来の時刻の記録は直近の集計に含めない
        book.add(one, .nano, at: now.addingTimeInterval(9 * 3600))
        #expect(asked(24) == 3)
        #expect(TallyBook(book.text) == book)
        #expect(TallyBook("壊れた\t行\nall\tnano\t1\n").isEmpty)
    }

    /// 終了前に保存して次の起動後に加算し、ファイルは一定の大きさに収める
    @Test func savesAndAdds() throws {
        let folder = temp.url
        let file = folder.appending(path: TallyLog.name)
        let first = TallyLog(folder)
        for _ in 0..<1000 { first.add(Tally(asked: 1, answered: 1, inTime: 1, seconds: 0.0185), .nano) }
        // 入力中は書き込まない（かかる時間は Performance で確かめる）
        #expect(!FileManager.default.fileExists(atPath: file.path))
        first.flush()
        let second = TallyLog(folder)
        second.add(Tally(stops: 1), .nano)
        let all = second.total.sum(.nano, hours: nil)
        #expect(all.asked == 1000 && all.stops == 1 && abs(all.average! - 0.0185) < 0.0001)
        #expect(TallyBook(try String(contentsOf: file, encoding: .utf8)).sum(.nano, hours: 24) == all)
        var full = TallyBook()
        for h in 0..<400 {
            for e in EngineKind.allCases {
                full.add(
                    Tally(asked: 3000, answered: 3000, inTime: 3000, seconds: 60, stops: 1), e,
                    at: Date(timeIntervalSinceNow: Double(-h) * 3600))
            }
        }
        full.prune(now: Date())
        #expect(full.text.utf8.count < 20_000, "\(full.text.utf8.count)")
    }
}
