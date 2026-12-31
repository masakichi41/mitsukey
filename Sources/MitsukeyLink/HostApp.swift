import AppKit

/// IME 本体のバンドル
public struct HostApp: Sendable {
    public let url: URL

    /// IME 本体から使う
    public static let main = HostApp(url: Bundle.main.bundleURL)
    /// 設定アプリとアップデーターから使う（IME 本体の Contents/Helpers/ にある）
    public static let enclosing = HostApp(
        url: (0..<3).reduce(Bundle.main.bundleURL) { u, _ in u.deletingLastPathComponent() })

    /// 実行中にアップデートで置き換えられても分かるよう、読み込み済みの値ではなくファイルから読む
    private func installed(_ key: String) -> String? {
        NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist"))?[key] as? String
    }
    public var installedBuild: String? { installed("CFBundleVersion") }
    public var installedVersion: String? { installed("CFBundleShortVersionString") }

    /// 入力中のキーを奪わないよう、アクティブにせずに開く
    /// 動いていない場合は、システムが起動してから Apple Event を配信する
    public func openInBackground(_ event: NSAppleEventDescriptor? = nil) async throws {
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false
        c.addsToRecentItems = false
        if let event { c.appleEvent = event }
        try await NSWorkspace.shared.openApplication(at: url, configuration: c)
    }
}
