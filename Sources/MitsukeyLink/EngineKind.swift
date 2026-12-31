import Foundation
import MitsukeyCore

public enum EngineKind: String, CaseIterable, Sendable, Codable {
    /// 軽量（CPU のみ）
    case nano
    /// 高精度（GPU で動作し、遅延時は CPU も併用）
    case medium

    public static let key = "engine"

    /// medium は配布物に含まれず、手動で配置した場合だけ選択できる
    public static var hasMedium: Bool {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return FileManager.default.fileExists(
            atPath: support.appendingPathComponent("Mitsukey/Models/medium/config.json").path)
    }

    /// 実際に使うモデルで、medium を選んだ後にモデルを削除した場合は nano になる
    public static func current(saved: String?) -> EngineKind {
        saved == medium.rawValue && hasMedium ? .medium : .nano
    }
    public static func current(in store: UserDefaults) -> EngineKind { current(saved: store.string(forKey: key)) }

    public var title: String { self == .nano ? "標準（nano）" : "高精度（medium）" }

    /// 漢字を表示するかどうかの判定の重みで、モデルごとに学習した値
    public var weights: JudgeWeights { self == .nano ? .nano : .medium }
}
