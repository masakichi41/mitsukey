import AppKit
import MitsukeyLink

/// 同梱元の IME 本体（設定アプリは Contents/Helpers/ にある）
enum IME {
    static let app = HostApp.enclosing
    static let url = app.url
    private static let info = Bundle(url: url)?.infoDictionary ?? [:]
    static let id = info["CFBundleIdentifier"] as? String ?? ""
    static let name = info["CFBundleName"] as? String ?? ""
    static let version = info["CFBundleShortVersionString"] as? String ?? ""
    static let canUpdate = Updates.isAvailable(info)
    private static let build = info["CFBundleVersion"] as? String
    private static var isRenewing = false
    static let store = UserDefaults(suiteName: id) ?? .standard

    /// 存在しないパスを開くとシステムのエラーも表示されるため、先に確認する
    static func check(_ file: URL) throws {
        guard (try? file.checkResourceIsReachable()) == true else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "Mitsukeyが見つからないため再インストールしてください"])
        }
    }

    /// 実行中に IME 本体がアップデートされた場合は、新しいバージョンの設定アプリを開き直す
    static func renewIfReplaced() {
        guard !isRenewing, let now = app.installedBuild, now != build else { return }
        isRenewing = true
        let c = NSWorkspace.OpenConfiguration()
        c.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    /// 既定のアプリが Xcode などの場合があるため、テキストエディットで開く
    static func openNotices() async throws {
        let file = url.appending(path: "Contents/Resources/Licenses.txt")
        try check(file)
        guard let editor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else {
            return
        }
        try await NSWorkspace.shared.open(
            [file], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
    }

    static func ask(_ errand: Errand) async throws {
        try check(url)
        try await errand.send(to: app)
    }

    static func restart() async throws {
        try check(url)
        await quit()
        restartMenu()
        try await app.openInBackground()
    }

    /// 未保存の分を書き込んで終了するよう要求し、応答がなければ強制終了する
    static func quit() async {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        apps.forEach { $0.terminate() }
        for _ in 0..<30 where apps.contains(where: { kill($0.processIdentifier, 0) == 0 }) {
            try? await Task.sleep(for: .milliseconds(50))
        }
        // 応答しない IME 本体と、IME 本体の終了後も数秒残る変換エンジンを止める
        // 応答しない IME 本体では、最後の確定から2秒以内の学習内容は保存されない
        running.forEach { kill($0, SIGKILL) }
        for _ in 0..<20 where !running.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// isTerminated は数秒遅れ、変換エンジンは NSRunningApplication に含まれないため、直接調べる
    private static var running: [pid_t] {
        var all = [pid_t](repeating: 0, count: 8192)
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let n = proc_listallpids(&all, Int32(all.count * MemoryLayout<pid_t>.size))
        return all.prefix(Int(max(0, n))).filter {
            $0 != getpid() && proc_pidpath($0, &path, UInt32(path.count)) > 0
                && path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }.hasPrefix(url.path + "/Contents/")
        }
    }

    /// メニューバーのアイコンが更新されないことがあるため、終了させてシステムに再起動させる
    private static func restartMenu() {
        for a in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextInputMenuAgent") {
            kill(a.processIdentifier, SIGTERM)
        }
    }

    /// KeyboardSettings.appex の画面の ID で、なくなっても「キーボード」設定は開く（macOS 27.3）
    enum KeyboardSettings: String { case textReplacements = "TextReplacements" }

    static func openKeyboardSettings(_ place: KeyboardSettings) {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?" + place.rawValue)!)
    }
}
