import AppKit
import MitsukeyLink
import Sparkle
import os

/// アップデートの確認、ダウンロード、署名の検証、置き換えの準備だけを行って終了する
/// 入力内容を扱う IME 本体と変換エンジンに通信機能を持たせないよう、プロセスを分ける
final class Updater: NSObject, NSApplicationDelegate, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    /// 同梱元の IME 本体（アップデーターは Contents/Helpers/ にある）
    private let host = (0..<3).reduce(Bundle.main.bundleURL) { u, _ in u.deletingLastPathComponent() }
    private let request: Updates.Request
    private lazy var store = UserDefaults(suiteName: Bundle(url: host)?.bundleIdentifier) ?? .standard
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "", category: "update")
    private var updater: SPUUpdater?
    private var prompt: Prompt?
    private var found: (version: String, notes: URL?)?

    init(_ request: Updates.Request) { self.request = request }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if request == .relaunch {
            Task { await relaunch() }
            return
        }
        guard let bundle = Bundle(url: host), Updates.isAvailable(bundle.infoDictionary) else { exit(0) }
        // 管理者権限が必要な場所では認証画面が表示されるため、開始しない
        guard FileManager.default.isWritableFile(atPath: host.deletingLastPathComponent().path),
            FileManager.default.isWritableFile(atPath: host.path)
        else { return fail("書き込み権限がありません") }
        let p = Prompt(hostBundle: bundle, delegate: self)
        p.onInstall = { [weak self] in self?.replace() }
        let u = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: p, delegate: self)
        (prompt, updater) = (p, u)
        do { try u.start() } catch { return fail("\(error)") }
        if request == .daily { u.checkForUpdatesInBackground() } else { u.checkForUpdates() }
        // サーバーが応答しない場合に、プロセスが残り続けるのを防ぐ
        DispatchQueue.main.asyncAfter(deadline: .now() + 1800) { [weak self] in
            if let self, self.found == nil { self.fail("30分以内に完了しませんでした") }
        }
    }

    /// 確認画面の表示中に、設定アプリからもう一度呼ばれた場合
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        updater?.checkForUpdates()
        return false
    }

    // MARK: IME 本体の置き換え

    private var running: [pid_t] {
        NSWorkspace.shared.runningApplications.filter {
            $0.bundleURL?.standardizedFileURL == host.standardizedFileURL
        }.map(\.processIdentifier)
    }
    private var installed: String? {
        NSDictionary(contentsOf: host.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    /// Sparkle は IME 本体を直ちに終了させるため、入力の途中を避けて IME 本体自身に終了させる
    private func replace() {
        note(.ready)
        let old = running
        Task {
            if !old.isEmpty {
                do { try await Errand.requestExit.send(to: host) } catch {
                    log.error("IME 本体に終了を要求できません \(error, privacy: .public)")
                }
            }
            // 新しい IME 本体の起動までこの画面を前面に残すと、
            // 元のアプリに戻った直後から正しく入力できる
            for _ in 0..<600
            where !(installed == found?.version && (old.isEmpty || running.contains { !old.contains($0) })) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard installed == found?.version else { return quit() }
            // false の場合だけ完了を知らせる画面が表示される
            prompt?.showUpdateInstalledAndRelaunched(false) { self.quit() }
        }
    }

    private func relaunch() async {
        // isTerminated は終了から数秒遅れて変わるため、プロセス ID で判定する
        let old = running
        func isRunning() -> Bool { old.contains { kill($0, 0) == 0 } }
        func wait(_ seconds: Double, while condition: () -> Bool) async {
            for _ in 0..<Int(seconds * 20) where condition() { try? await Task.sleep(for: .milliseconds(50)) }
        }
        await wait(10) { isRunning() }
        // 入力が始まり、IME 本体が終了を取りやめた場合
        guard !isRunning() else { exit(0) }
        // 置き換えに失敗した場合は、10秒待って元のバージョンを起動する
        let status = store.string(forKey: UpdateStatus.key).flatMap(UpdateStatus.init)
        let next = status?.state == .ready ? status?.version : nil
        await wait(10) { next != nil && self.installed != next }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false
        c.addsToRecentItems = false
        do { try await NSWorkspace.shared.openApplication(at: host, configuration: c) } catch {
            log.error("IME 本体を起動できません \(error, privacy: .public)")
        }
        log.notice("IME 本体を起動 \(self.installed ?? "", privacy: .public)")
        exit(0)
    }

    // MARK: 状態の保存

    private func note(_ state: UpdateStatus.State) {
        log.notice("\(state.rawValue, privacy: .public) \(self.found?.version ?? "", privacy: .public)")
        store.set(UpdateStatus(state, version: found?.version, notes: found?.notes).rawValue, forKey: UpdateStatus.key)
    }

    private func fail(_ why: String) {
        log.error("\(why, privacy: .public)")
        note(found == nil ? .failed : .available)
        quit()
    }

    /// UserDefaults は別プロセスが非同期に書き込むため、完了前に終了しないよう待つ
    private func quit() {
        store.synchronize()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
    }

    // MARK: SPUUpdaterDelegate

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        found = (item.displayVersionString, item.fullReleaseNotesURL ?? item.releaseNotesURL ?? item.infoURL)
        note(.available)
    }
    /// パッケージ形式のアップデートは管理者権限が必要なため拒否する
    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem, updateCheck: SPUUpdateCheck) throws
    {
        if item.installationType != "application" { throw CocoaError(.featureUnsupported) }
    }
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        guard prompt?.isReplacing != true else { return }
        if let error = error as NSError?, found == nil {
            let isLatest = error.domain == SUSparkleErrorDomain && error.code == Int(SUError.noUpdateError.rawValue)
            guard isLatest else { return fail("\(error)") }
            note(.latest)
        }
        quit()
    }

    // MARK: SPUStandardUserDriverDelegate

    let supportsGentleScheduledUpdateReminders = true
    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool { false }
    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        guard !handleShowingUpdate else { return }
        // 入力中のキーを奪わないよう、アクティブにせず前面に表示する
        DispatchQueue.main.async { for w in NSApp.windows { w.orderFrontRegardless() } }
    }
    func standardUserDriverAllowsMinimizableStatusWindow() -> Bool { false }
}

/// Sparkle 標準の画面のうち、インストールの実行だけを差し替える
final class Prompt: SPUStandardUserDriver {
    var onInstall: () -> Void = {}
    private(set) var isReplacing = false

    override func showUpdateFound(
        with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        super.showUpdateFound(with: item, state: state) { [weak self] choice in
            if choice == .install, state.stage == .installing { self?.install(reply) } else { reply(choice) }
        }
    }
    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        super.showReady { [weak self] choice in if choice == .install { self?.install(reply) } else { reply(choice) } }
    }
    override func dismissUpdateInstallation() { if !isReplacing { super.dismissUpdateInstallation() } }

    /// .dismiss を返すと、IME 本体が終了したときに Sparkle が置き換える
    private func install(_ reply: (SPUUserUpdateChoice) -> Void) {
        isReplacing = true
        reply(.dismiss)
        // true の場合だけ「インストール中」と表示される
        showInstallingUpdate(withApplicationTerminated: true, retryTerminatingApplication: {})
        onInstall()
    }
}

guard let request = CommandLine.arguments.dropFirst().compactMap(Updates.Request.init).first else {
    print("使い方: MitsukeyUpdater --daily | --check | --relaunch")
    exit(2)
}
let updater = Updater(request)
NSApplication.shared.delegate = updater
NSApplication.shared.run()
