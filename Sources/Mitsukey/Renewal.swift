import AppKit
import Carbon
import MitsukeyLink
import os

/// 確認と準備はアップデーターが行い、IME 本体は入力の途中を避けて終了する
/// 終了後に Sparkle が置き換え、アップデーターが新しい IME 本体を起動する
final class Renewal {
    static let shared = Renewal()
    private var pendingExit: Updates.Reason?
    private var isLeaving = false
    private var timers: [Timer] = []
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "", category: "update")

    func start() {
        log.notice("起動 バージョン \(Self.build(Bundle.main.infoDictionary), privacy: .public)")
        // 起動の処理を遅らせないよう、初回の確認まで時間を空ける
        every(3600, first: 600) { [weak self] in self?.look() }
        // 置き換え中に古いバージョンが再び起動した場合に、すぐに検知して終了する
        for t in [5.0, 30] {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in self?.yieldIfReplaced() }
        }
    }

    private func look() {
        yieldIfReplaced()
        guard pendingExit == nil, Updates.isAvailable(Bundle.main.infoDictionary), Settings.isOn(.checksForUpdates)
        else {
            return
        }
        let last = UserDefaults.standard.string(forKey: UpdateStatus.key).flatMap(UpdateStatus.init)?.date
        if Updates.isDue(last) { Updates.run(.daily, in: Bundle.main.bundleURL) }
    }

    /// Homebrew や手動でのアップデートも検知する
    private func yieldIfReplaced() {
        let now = Self.build(
            NSDictionary(contentsOf: Bundle.main.bundleURL.appending(path: "Contents/Info.plist")) as? [String: Any])
        guard !now.isEmpty, now != Self.build(Bundle.main.infoDictionary) else { return }
        log.notice("インストール済みのバージョンと異なる \(now, privacy: .public)")
        requestExit(.replaced)
    }
    private static func build(_ info: [String: Any]?) -> String { info?["CFBundleVersion"] as? String ?? "" }

    func requestExit(_ reason: Updates.Reason) {
        let isFirst = pendingExit == nil
        // ユーザーの操作による要求を優先する
        if pendingExit != .asked { pendingExit = reason }
        if isFirst { every(5, first: 1) { [weak self] in self?.leaveIfPossible() } } else { leaveIfPossible() }
    }

    private func leaveIfPossible() {
        guard mayLeave, !isLeaving else { return }
        isLeaving = true
        Updates.run(.relaunch, in: Bundle.main.bundleURL) { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.leave() } }
        }
    }

    /// アップデーターの起動を待つ間に入力が始まった場合は、終了を見送る
    private func leave() {
        isLeaving = false
        guard mayLeave else { return }
        log.notice("アップデートのため終了")
        Shared.flush()
        exit(0)
    }

    private var mayLeave: Bool {
        guard let pendingExit else { return false }
        let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        let id = current.flatMap { TISGetInputSourceProperty($0, kTISPropertyBundleID) }.map {
            Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String
        }
        return Updates.mayLeave(
            for: pendingExit, isSelected: id == Bundle.main.bundleIdentifier,
            isComposing: InputController.isComposing,
            secondsSinceKeyDown: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown))
    }

    private func every(_ interval: Double, first: Double, _ work: @escaping () -> Void) {
        let t = Timer(fire: .now + first, interval: interval, repeats: true) { _ in MainActor.assumeIsolated { work() }
        }
        t.tolerance = interval / 10
        RunLoop.main.add(t, forMode: .common)
        timers.append(t)
    }
}
