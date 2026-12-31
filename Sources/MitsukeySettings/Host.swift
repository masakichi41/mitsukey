import AppKit
import Carbon
import MitsukeyCore
import MitsukeyLink

/// 同梱元の IME 本体（設定アプリは Contents/Helpers/ にある）
enum Host {
    static let url = (0..<3).reduce(Bundle.main.bundleURL) { u, _ in u.deletingLastPathComponent() }
    private static let info = Bundle(url: url)?.infoDictionary ?? [:]
    static let id = info["CFBundleIdentifier"] as? String ?? ""
    static let name = info["CFBundleName"] as? String ?? ""
    static let version = info["CFBundleShortVersionString"] as? String ?? ""
    static let canUpdate = Updates.isAvailable(info)
    private static let build = info["CFBundleVersion"] as? String
    private static var isRenewing = false
    static let store = UserDefaults(suiteName: id) ?? .standard

    static var isEnabled: Bool { sources.contains(where: isSelectable) }
    private static var sources: [TISInputSource] {
        TISCreateInputSourceList([kTISPropertyBundleID: id] as CFDictionary, false)?.takeRetainedValue()
            as? [TISInputSource] ?? []
    }
    private static func isSelectable(_ s: TISInputSource) -> Bool {
        TISGetInputSourceProperty(s, kTISPropertyInputSourceIsSelectCapable).map {
            Unmanaged<CFBoolean>.fromOpaque($0).takeUnretainedValue() == kCFBooleanTrue
        } ?? false
    }

    /// 初回はシステムがユーザーに許可を求めるため、完了まで最大1分ほど待つ
    static func enable() async -> Bool {
        let p = Process()
        p.executableURL = Bundle(url: url)?.executableURL
        p.arguments = ["--register"]
        p.standardOutput = FileHandle.nullDevice
        return await withCheckedContinuation { c in
            p.terminationHandler = { c.resume(returning: $0.terminationStatus == 0) }
            do { try p.run() } catch {
                p.terminationHandler = nil
                c.resume(returning: false)
            }
        }
    }

    /// かなキーは最後に使った日本語入力に切り替わるため、一度選択してから元の入力ソースに戻す
    static func touch() {
        guard let now = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
            let mine = sources.first(where: isSelectable), now != mine, TISSelectInputSource(mine) == noErr
        else { return }
        TISSelectInputSource(now)
    }

    private static var others: Int {
        let all =
            TISCreateInputSourceList(
                [
                    kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource as Any,
                    kTISPropertyInputSourceIsSelectCapable: true,
                ] as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource]
        return max(0, (all?.count ?? 0) - sources.filter(isSelectable).count)
    }

    static var switchHint: String { SwitchKeys.current.hint(others: others) }

    /// 存在しないパスを開くとシステムのエラーも表示されるため、先に確認する
    private static func check(_ file: URL) throws {
        guard (try? file.checkResourceIsReachable()) == true else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "Mitsukeyが見つからないため再インストールしてください"])
        }
    }

    /// 実行中に IME 本体がアップデートされた場合は、新しいバージョンの設定アプリを開き直す
    static func renewIfReplaced() {
        guard !isRenewing,
            let now = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist"))?["CFBundleVersion"]
                as? String, now != build
        else { return }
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
        try await errand.send(to: url)
    }

    static func restart() async throws {
        try check(url)
        await quit()
        restartMenu()
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false
        c.addsToRecentItems = false
        try await NSWorkspace.shared.openApplication(at: url, configuration: c)
    }

    /// 未保存の分を書き込んで終了するよう要求し、応答がなければ強制終了する
    private static func quit() async {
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
                && String(cString: path).hasPrefix(url.path + "/Contents/")
        }
    }

    /// メニューバーのアイコンが更新されないことがあるため、終了させてシステムに再起動させる
    private static func restartMenu() {
        for a in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextInputMenuAgent") {
            kill(a.processIdentifier, SIGTERM)
        }
    }

    static var isFromBrew: Bool {
        ["/opt/homebrew", "/usr/local"].contains {
            FileManager.default.fileExists(atPath: "\($0)/Caskroom/\(name.lowercased())")
        }
    }

    /// 削除済みの項目が入力ソースの一覧に残るのを防ぐため、先に入力ソースを無効にする
    static func uninstall(deletesLearning: Bool) async throws {
        try check(url)
        for s in TISCreateInputSourceList([kTISPropertyBundleID: id] as CFDictionary, true)?.takeRetainedValue()
            as? [TISInputSource] ?? []
        { TISDisableInputSource(s) }
        await quit()
        let support = LearningFiles.folder.deletingLastPathComponent()
        let library = URL.homeDirectory.appending(path: "Library")
        // ランチャーは、pkg では ~/Applications、Homebrew では /Applications にインストールされる
        let openers = [URL.homeDirectory, URL(filePath: "/")].map {
            $0.appending(path: "Applications/\(Bundle.main.bundleURL.lastPathComponent)")
        }
        let updater = Helper.updater.id(of: id)
        let updates = ["Caches/\(id)", "Caches/\(updater)", "HTTPStorages/\(updater)"].map {
            library.appending(path: $0)
        }
        // 手動で配置したモデルは削除しない
        let extra = openers + updates + [HealthLog.folder] + (deletesLearning ? [LearningFiles.folder] : [])
        for u in extra where FileManager.default.fileExists(atPath: u.path) {
            try FileManager.default.trashItem(at: u, resultingItemURL: nil)
        }
        if (try? FileManager.default.contentsOfDirectory(atPath: support.path))?.isEmpty == true {
            try FileManager.default.trashItem(at: support, resultingItemURL: nil)
        }
        if deletesLearning {
            store.removePersistentDomain(forName: id)
            UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
        }
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        NSApp.terminate(nil)
    }

    /// KeyboardSettings.appex の画面の ID で、なくなっても「キーボード」設定は開く（macOS 27.3）
    enum KeyboardSettings: String { case textReplacements = "TextReplacements" }

    static func openKeyboardSettings(_ place: KeyboardSettings) {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?" + place.rawValue)!)
    }
}
