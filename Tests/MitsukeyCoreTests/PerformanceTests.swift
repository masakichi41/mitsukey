import Foundation
import MitsukeyCore
import Testing

@testable import MitsukeyLink

/// 実時間を測るテストで、ほかのテストと並列に動かすと結果が安定しない
/// 既定では実行しない。確かめるときは、最適化したビルドでこのスイートだけを実行する
/// （MITSUKEY_PERF_TESTS=1 MITSUKEY_FAST=1 swift test --filter Performance）
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MITSUKEY_PERF_TESTS"] != nil), .serialized)
struct Performance {
    private let clock = ContinuousClock()
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "mitsukey-test-\(UUID().uuidString)")
    }

    /// 記録はキー入力を処理するスレッドから追加するため、呼び出し側を待たせない
    @Test func healthLogReturnsAtOnce() {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = HealthLog(folder)
        let took = clock.measure { for _ in 0..<100 { log.add(.late, .medium) } }
        #expect(took < .milliseconds(20), "\(took)")
        log.finish()
    }

    @Test func tallyLogReturnsAtOnce() {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = TallyLog(folder)
        let took = clock.measure {
            for _ in 0..<1000 { log.add(Tally(asked: 1, answered: 1, inTime: 1, seconds: 0.0185), .nano) }
        }
        #expect(took < .milliseconds(20), "\(took)")
        log.flush()
    }

    /// 設定アプリの学習語の一覧は、上限まで学習した状態でもすぐに表示して絞り込める
    @Test func learnedWordsStayQuickWhenFull() {
        var items: [WordEntry] = []
        let read = clock.measure { items = LearnedWords.read(LearnedWordsTests.full) }
        let find = clock.measure { #expect(items.matching("記99").count == 111) }
        #expect(read < .seconds(2), "\(read)")
        #expect(find < .milliseconds(200), "\(find)")
    }
}
