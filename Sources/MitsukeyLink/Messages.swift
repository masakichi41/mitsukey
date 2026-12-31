import MitsukeyCore

public enum EngineKind: String, CaseIterable, Sendable, Codable {
    /// 軽量（CPU のみ）
    case nano
    /// 高精度（GPU で動作し、遅延時は CPU も併用）
    case medium
}

/// IME 本体から変換エンジンへの依頼
public enum Request: Sendable, Codable {
    /// モデルの読み込み中にハングしても強制終了できるよう、先にプロセス ID を受け取る
    case hello
    case configure(kind: EngineKind, words: [UserWord], learns: Bool, showsEmoji: Bool, usesWords: Bool)
    /// 新しい id が届いたら古い依頼は省略してよい（先読みの isAhead は、ほかの依頼を省略させない）
    /// others は同じキー入力に対する別の読みで、最も確からしいものを選んで返す
    case convert(id: Int, reading: String, others: [String], left: String, isAhead: Bool)
    case convertKeys(id: Int, keys: String, others: [String], left: String)
    case list(reading: String, left: String)
    /// タイプミスを修正した読みの検索
    case correct(id: Int, keys: String, left: String)
    case predict(Prediction.Query)
    case learn([Learned])
    case forget(Word)
    case restore(Word)
    case forgetLearning
    case fault(Fault)

    /// 変換エンジンのクラッシュやハングからの復帰を、--check-engine で確認するために使う
    /// XPC サービスは IME 本体に同梱しているため、ほかのアプリからは送信できない
    public enum Fault: String, Sendable, Codable { case crash, hang }
}

public enum Reply: Sendable, Codable {
    case ready(pid: Int32, isLoaded: Bool)
    case conversion(Conversion)
    /// of は、選んだ読みのキー入力
    case keys([KeyWord], of: String)
    case choices([Choice])
    case fix(Typo.Fix?)
    case skipped
    case done
}
