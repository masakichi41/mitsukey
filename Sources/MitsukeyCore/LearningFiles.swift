import Foundation

/// 変換学習のリセットで削除するファイル
public enum LearningFiles {
    public static let folder = URL.applicationSupportDirectory.appending(path: "Mitsukey/Learning")
    /// .new は書きかけ、.broken は読めずに退避したもの、input.* は旧バージョンの入力履歴
    public static let engine = ["history.tsv", "history.new", "history.broken", "input.tsv", "input.broken"]
    public static let phrases = ["phrases.tsv", "phrases.tsv.new", "phrases.tsv.broken"]

    public static func remove(_ names: [String], in folder: URL) {
        for name in names { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }
}
