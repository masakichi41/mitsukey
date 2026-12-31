import Foundation

/// テストごとの一時フォルダで、解放時に中身ごと削除する
///
/// スイートのプロパティとして持つ（ローカル変数にすると、
/// 最後に使った時点で解放されて削除されることがある）
public final class TempFolder: Sendable {
    public let url: URL

    /// create が false なら場所だけを決める（フォルダが無い状態からの動作を確かめる場合）
    public init(create: Bool = true) {
        url = FileManager.default.temporaryDirectory.appending(path: "mitsukey-test-\(UUID().uuidString)")
        if create { try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    public func file(_ name: String) -> URL { url.appending(path: name) }

    /// このフォルダに保存する UserDefaults（実際の設定を読み書きしない）
    public func defaults(_ name: String) -> UserDefaults { UserDefaults(suiteName: file(name).path)! }
}
