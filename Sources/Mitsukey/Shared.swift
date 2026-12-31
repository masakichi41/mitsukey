import AppKit
import MitsukeyCore
import MitsukeyLink
import os

/// IME 本体で共有する、プロセスに1つだけの部品と状態
enum Shared {
    /// 変換エンジンからの通知は、メインスレッド以外で届く
    nonisolated private static let health = HealthLog()
    static let tally = TallyLog()
    static let engine = EngineClient(onHealthEvent: { health.add($0, $1) }, tally: tally)
    /// 変換エンジンの起動前と停止中は、遅延として数えない
    static func late() { if engine.isReady { health.add(.late, Settings.engine) } }
    static let phrases = PhraseStore()
    static let words = UserDictionary()
    static let panel = CandidatePanel()
    static let marker = ClauseMarker()
    static let keys = KeysPanel()
    // 入力ソースの切り替えで InputController が再生成されるため、引き継ぐ値をここに置く
    /// 直前に確定した文
    static var last: [Segment] = []
    static var context = (app: "", text: "")
    /// 直前にかなキーを押した時刻（システム起動からの秒数）
    static var lastKana = 0.0

    /// テストの入力が混ざらないよう、入力ソースとして動作するときだけ呼ぶ
    static func openPhrases() {
        phrases.open(LearningFiles.folder.appending(path: LearningFiles.phrases[0]))
    }

    static func flush() {
        phrases.flush()
        tally.flush()
    }

    /// 入力ソースとして動作するときだけ呼ぶ
    static func openWords() {
        words.onStatusChange = { UserDefaults.standard.set($0.rawValue, forKey: DictionaryStatus.key) }
        words.onUpdate = {
            Logger(category: "words").notice("ユーザ辞書を読みました \(words.words.count)語")
            InputController.reload()
        }
        words.open()
    }
}
