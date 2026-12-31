import Foundation
import os

/// IME 本体と、同梱するアプリの識別子
public enum AppID {
    /// App/Info.plist の CFBundleIdentifier と同じ値にする
    public static let host = "dev.masakichi41.inputmethod.Mitsukey"
}

/// IME 本体の Contents/Helpers/ に同梱するアプリで、バンドル ID の末尾で区別する
/// IME 本体と同時に更新されるよう同梱し、不具合で入力まで止まるのを防ぐためプロセスは分ける
public enum Helper: String, Sendable {
    case settings = "Settings"
    case updater = "Updater"

    public func id(of host: String) -> String { host + "." + rawValue }

    public func url(in host: URL) -> URL? {
        let all =
            (try? FileManager.default.contentsOfDirectory(
                at: host.appending(path: "Contents/Helpers"), includingPropertiesForKeys: nil)) ?? []
        return all.first {
            $0.pathExtension == "app" && Bundle(url: $0)?.bundleIdentifier?.hasSuffix("." + rawValue) == true
        }
    }
}

extension Logger {
    /// IME 本体のログを、コンソールで1つの subsystem に絞り込めるようにする
    public init(category: String) { self.init(subsystem: AppID.host, category: category) }
}
