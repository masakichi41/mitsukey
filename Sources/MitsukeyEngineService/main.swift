// 変換が異常終了しても入力中の文字が失われないよう、IME 本体とは別プロセスにする
import Foundation
import MitsukeyCore
import MitsukeyEngine
import MitsukeyLink
import XPC

let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Mitsukey")
// 配布用のビルドはモデルを同梱し、無い場合は手動で配置したものを使う
let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Models")
let engine = Engine(models: [bundled, support.appendingPathComponent("Models")], learning: LearningFiles.folder)

@Sendable func handle(_ request: Request, reply: @escaping @Sendable (Reply) -> Void) {
    switch request {
    case .hello: reply(.ready(pid: getpid(), isLoaded: false))
    case .configure(let kind, let words, let learns, let showsEmoji, let usesWords):
        engine.configure(kind: kind, words: words, learns: learns, showsEmoji: showsEmoji, usesWords: usesWords) {
            reply(.ready(pid: getpid(), isLoaded: $0))
        }
    case .convert(let id, let reading, let others, let left, let isAhead):
        engine.convert(id: id, reading: reading, others: others, left: left, isAhead: isAhead) {
            reply($0.map(Reply.conversion) ?? .skipped)
        }
    case .convertKeys(let id, let keys, let others, let left):
        engine.convertKeys(id: id, keys: keys, others: others, left: left) {
            reply($0.map { .keys($0.words, of: $0.keys) } ?? .skipped)
        }
    case .list(let reading, let left): engine.list(reading, left: left) { reply($0.map(Reply.choices) ?? .skipped) }
    case .correct(let id, let keys, let left): engine.correct(id: id, keys: keys, left: left) { reply(.fix($0)) }
    case .predict(let q): engine.predict(q) { reply(.choices($0)) }
    case .learn(let words):
        engine.learn(words)
        reply(.done)
    case .forget(let word):
        engine.forget(word)
        reply(.done)
    case .restore(let word):
        engine.restore(word)
        reply(.done)
    case .forgetLearning:
        engine.forgetLearning()
        reply(.done)
    // テスト用
    case .fault(.crash): abort()
    case .fault(.hang): Thread.sleep(forTimeInterval: 60)
    }
}

/// 受信したメッセージに、別のキューから返信するためのラッパー
struct Pending: @unchecked Sendable { let message: XPCReceivedMessage }

// アイドル時にシステムに終了されると、次の入力でモデルの読み込みを待つことになる
xpc_transaction_begin()

let replies = DispatchQueue(label: "mitsukey.engine.replies", qos: .userInteractive)
let listener = try XPCListener(service: EngineClient.service) { request in
    request.accept { (message: XPCReceivedMessage) -> (any Encodable)? in
        guard let r = try? message.decode(as: Request.self) else { return nil }
        let pending = Pending(message: message)
        return message.handoffReply(to: replies) { handle(r) { pending.message.reply($0) } }
    }
}
withExtendedLifetime(listener) { dispatchMain() }
