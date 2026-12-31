import MitsukeyCore

extension EngineKind {
    /// 漢字を表示するかどうかの判定の重みで、モデルごとに学習した値
    public var weights: JudgeWeights { self == .nano ? .nano : .medium }
}
