import Foundation
import MitsukeyCore

/// ~/Library/Application Support/Mitsukey にあるフォルダ（変換学習は LearningFiles.folder）
public enum SupportFolder {
    public static let root = LearningFiles.folder.deletingLastPathComponent()
    public static let health = root.appending(path: "Health")
    /// 手動で配置したモデル
    public static let models = root.appending(path: "Models")

    /// 入力に関する記録を置くため、ほかのユーザーが読めない権限で作る
    public static func create(_ folder: URL) throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// 書き込み中に異常終了しても元の内容が残るよう、別名で書いてから置き換える
    public static func write(_ text: String, to file: URL) throws {
        try create(file.deletingLastPathComponent())
        try Data(text.utf8).write(to: file, options: .atomic)
    }
}
