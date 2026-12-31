import Foundation
import Testing
import XPC

@testable import MitsukeyCore
@testable import MitsukeyLink

/// 受け取ったメッセージをそのまま返す、プロセス内の XPC の接続
///
/// IME 本体と変換エンジンの間と同じ符号化を通すために使う（JSON などの別の形式では、
/// XPC で運べない値を見逃す）
private final class Loopback<Message: Codable & Sendable>: Sendable {
    private let listener: XPCListener
    private let session: XPCSession

    init() throws {
        listener = XPCListener { request in
            request.accept { (message: XPCReceivedMessage) -> (any Encodable)? in
                // 変換エンジンと同じ方法で読み取る（読み取れなければ返信せず、送信側が失敗する）
                try? message.decode(as: Message.self)
            }
        }
        session = try XPCSession(endpoint: listener.endpoint)
    }

    deinit {
        session.cancel(reason: "テストの終了")
        listener.cancel()
    }

    func echo(_ message: Message) throws -> Message { try session.sendSync(message) }
}

/// Request と Reply は Equatable ではないため、キーの順序を固定した JSON で比べる
private func text(_ value: some Encodable) throws -> String {
    let e = JSONEncoder()
    e.outputFormatting = [.sortedKeys]
    return String(decoding: try e.encode(value), as: UTF8.self)
}

/// IME 本体と変換エンジンの間でやり取りする値が、XPC を通っても変わらないこと
///
/// 届かなければ変換エンジンは返信せず、IME 本体は3秒後にハングとみなして再起動する
@Suite struct MessagesTests {
    private static let words = [Word("今日", "きょう"), Word("は", "は"), Word("GitHub", "github")]
    private static let stats = ReadingStats(
        next: [
            .init(end: -9.5, particle: 0.25, entropy: 1.5, best: -0.125),
            .init(end: 0, particle: 0, entropy: 0, best: 0),
        ],
        logp: [-3.75, 0])
    private static let choices: [Choice] = {
        var plain = Choice(words)
        plain.isFirstClauseOnly = true
        plain.isUnlikely = true
        plain.scriptName = "カタカナ"
        return [plain, Choice([Word("今日は", "きょうは")], mark: .corrected), Choice("改行\nを含む", "かいぎょうをふくむ")]
    }()

    private static let requests: [(name: String, value: Request)] = [
        ("hello", .hello),
        (
            "configure",
            .configure(
                kind: .medium, words: [UserWord("めーる", "user@example.com"), UserWord("1", "①")].compactMap { $0 },
                learns: true, showsEmoji: false, usesWords: true)
        ),
        ("configure(empty)", .configure(kind: .nano, words: [], learns: false, showsEmoji: true, usesWords: false)),
        (
            "convert",
            .convert(id: 7, reading: "きょうは", others: ["きょうわ", ""], left: "「昨日」と😀\n", isAhead: true)
        ),
        ("convertKeys", .convertKeys(id: .max, keys: "githubde", others: [], left: "")),
        ("list", .list(reading: "こうえん", left: "今日は")),
        ("correct", .correct(id: 0, keys: "kyouhs", left: "")),
        (
            "predict",
            .predict(.init(reading: "きょうはこう", left: "", typed: "こう", before: "今日は", past: choices))
        ),
        (
            "learn",
            .learn([Learned("今日", "きょう", isChosen: true), Learned("は", "は", isChosen: false, isConverted: false)])
        ),
        ("learn(empty)", .learn([])),
        ("forget", .forget(Word("今日", "きょう"))),
        ("restore", .restore(Word("今日", "きょう"))),
        ("forgetLearning", .forgetLearning),
        ("fault", .fault(.crash)),
    ]

    private static let replies: [(name: String, value: Reply)] = [
        ("ready", .ready(pid: .max, isLoaded: true)),
        (
            "conversion",
            .conversion(
                Conversion(
                    reading: "きょうは",
                    candidates: [Candidate(words: words, score: -12.5), Candidate(words: [], score: 0)],
                    hints: Candidate.Kind.allNames.map { Candidate(words: words, score: 0, kind: $0) }, stats: stats,
                    rereading: Candidate(words: words, score: -0.5)))
        ),
        // 読みモデルが使えないときは stats が無い
        ("conversion(plain)", .conversion(Conversion(reading: "", candidates: [], stats: nil))),
        ("keys", .keys([KeyWord("GitHub", keys: "github"), KeyWord("で", keys: "de")], of: "githubde")),
        ("choices", .choices(choices)),
        (
            "fix",
            .fix(Typo.Fix(keys: "kyouha", reading: "きょうは", head: 3, tail: 0, gain: 20.5, lead: -1.25, words: words))
        ),
        // 直せる箇所が無かった場合
        ("fix(none)", .fix(nil)),
        ("skipped", .skipped),
        ("done", .done),
    ]

    @Test(arguments: requests.map(\.name)) func requestSurvivesXPC(_ name: String) throws {
        let sent = try #require(Self.requests.first { $0.name == name }).value
        let received = try Loopback<Request>().echo(sent)
        #expect(try text(received) == text(sent))
    }

    @Test(arguments: replies.map(\.name)) func replySurvivesXPC(_ name: String) throws {
        let sent = try #require(Self.replies.first { $0.name == name }).value
        let received = try Loopback<Reply>().echo(sent)
        #expect(try text(received) == text(sent))
    }

    /// case を増やすと下の switch がコンパイルできなくなるので、そのときに上の表へ値を足し、
    /// ここの数も増やす
    @Test func everyCaseIsListed() {
        func kind(_ r: Request) -> String {
            switch r {
            case .hello: "hello"
            case .configure: "configure"
            case .convert: "convert"
            case .convertKeys: "convertKeys"
            case .list: "list"
            case .correct: "correct"
            case .predict: "predict"
            case .learn: "learn"
            case .forget: "forget"
            case .restore: "restore"
            case .forgetLearning: "forgetLearning"
            case .fault: "fault"
            }
        }
        func kind(_ r: Reply) -> String {
            switch r {
            case .ready: "ready"
            case .conversion: "conversion"
            case .keys: "keys"
            case .choices: "choices"
            case .fix: "fix"
            case .skipped: "skipped"
            case .done: "done"
            }
        }
        #expect(Set(Self.requests.map { kind($0.value) }).count == 12)
        #expect(Set(Self.replies.map { kind($0.value) }).count == 7)
    }
}

extension Candidate.Kind {
    fileprivate static let allNames: [Candidate.Kind] = [.registered, .english, .spelling, .marks, .symbol]
}
