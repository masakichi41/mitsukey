/// 状態の更新に伴って呼び出し側が実行する処理
public enum Effect: Sendable, Equatable {
    case insert(String)
    /// 直前に確定した文字列を削除し、未確定文字列として表示し直す
    case takeBack(String)
    /// isAhead は表示前の読みの先行変換
    /// others は同じローマ字の別の読み（sonna の「そんあ」と「そんな」で、有力なほうの結果が返る）
    case convert(reading: String, left: String, isAhead: Bool, others: [String] = [])
    /// 英語まじりのローマ字の変換（others は別の読み方のローマ字で、sonna なら sonnna）
    case convertKeys(keys: String, left: String, others: [String] = [])
    /// 1つの読みの候補一覧
    case list(reading: String, left: String)
    /// 入力ミスを訂正した読みの検索
    case correct(keys: String, left: String)
    case predict(Prediction.Query)
    /// どの語を学習するかは受け取った側が決める
    case learn([Learned])
    /// 経過後に fired(_:token:) を呼ぶ
    case timer(Timer, token: Int)
}

public enum Timer: Sendable, Equatable {
    /// 入力が止まりかけた時点（候補の表示に間に合うよう訂正と予測を依頼する）
    case lull
    /// 入力の停止（かなで表示していた漢字と候補を表示する）
    case pause
    /// 変換待ちの上限
    case wait

    /// 停止の判定は lull と pause の合計（候補が届くまでの時間を見込んで短めにする）
    public var milliseconds: Int {
        switch self {
        case .lull: 200
        case .pause: 60
        case .wait: 300
        }
    }
}

public struct Learned: Sendable, Equatable, Codable {
    public var surface: String, reading: String
    public var isChosen: Bool
    /// 変換前のかなや F7 などで文字種を変えた語は false（学習しない）
    public var isConverted = true
    public init(_ surface: String, _ reading: String, isChosen: Bool, isConverted: Bool = true) {
        self.surface = surface
        self.reading = reading
        self.isChosen = isChosen
        self.isConverted = isConverted
    }
}
