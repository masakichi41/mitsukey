import AppKit

/// 通信は、IME 本体に同梱したアップデーター（MitsukeyUpdater）だけが行う
public enum Updates {
    public enum Request: String, Sendable {
        /// IME 本体が1日に1回呼び、アップデートがある場合だけ画面を表示する
        case daily = "--daily"
        /// 設定アプリでのユーザーの操作で呼び、結果を必ず表示する
        case check = "--check"
        /// IME 本体の終了直前に呼び、置き換え後の IME 本体を起動する
        /// システムに任せると次のキー入力まで起動せず、最初の数文字が英字のまま入力される
        case relaunch = "--relaunch"
    }

    /// 公開鍵かフィードの URL がないビルドでは、アップデートの機能を使わない
    public static func isAvailable(_ info: [String: Any]?) -> Bool {
        ["SUPublicEDKey", "SUFeedURL"].allSatisfy { (info?[$0] as? String)?.isEmpty == false }
    }

    /// 時計が戻っていた場合も確認する
    public static func isDue(_ last: Date?, now: Date = Date()) -> Bool {
        last.map { !(0..<86_400).contains(now.timeIntervalSince($0)) } ?? true
    }

    /// IME 本体を終了する理由
    public enum Reason: Sendable {
        /// 置き換え済みで、古い IME 本体が新しい同梱アプリと一緒に動いている
        case replaced
        /// ユーザーが「インストールして再起動」を押した
        case asked
    }

    /// 使用中に IME 本体を置き換えると、開いている入力欄の次の1文字が英字のまま入力される
    /// ユーザーの操作でない場合は、ほかの入力ソースに切り替わるか、入力が2分止まるまで待つ
    public static func mayLeave(for reason: Reason, isSelected: Bool, isComposing: Bool, secondsSinceKeyDown: Double)
        -> Bool
    {
        // 変換エンジンが学習内容を書き終えるまで、最後の確定から2秒かかる
        guard !isComposing, secondsSinceKeyDown >= 3 else { return false }
        return !isSelected || reason == .asked || secondsSinceKeyDown >= 120
    }

    public static func helper(_ suffix: String, in host: URL) -> URL? {
        let all =
            (try? FileManager.default.contentsOfDirectory(
                at: host.appending(path: "Contents/Helpers"), includingPropertiesForKeys: nil)) ?? []
        return all.first {
            $0.pathExtension == "app" && Bundle(url: $0)?.bundleIdentifier?.hasSuffix("." + suffix) == true
        }
    }

    public static func run(_ request: Request, in host: URL, started: @escaping @Sendable () -> Void = {}) {
        guard let updater = helper("Updater", in: host) else { return started() }
        // 前日の確認画面が残っている場合に開き直すと、画面がアクティブになり入力中のキーを奪う
        if request == .daily, NSWorkspace.shared.runningApplications.contains(where: { $0.bundleURL == updater }) {
            return started()
        }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = request == .check
        c.addsToRecentItems = false
        c.arguments = [request.rawValue]
        // 終了直前のアップデーターが残っている場合に、依頼が届かなくなるのを防ぐ
        c.createsNewApplicationInstance = request == .relaunch
        NSWorkspace.shared.openApplication(at: updater, configuration: c) { _, _ in started() }
    }
}

/// 最後に確認したときの状態で、アップデーターが書き込み、設定アプリが表示する
public struct UpdateStatus: Sendable, Equatable {
    public enum State: String, Sendable, Codable {
        case latest, available
        /// 準備が完了し、IME 本体の終了を待っている
        case ready
        case failed
    }
    public static let key = "updateStatus"
    public var state: State, date: Date
    public var version: String?, notes: URL?

    public init(_ state: State, version: String? = nil, notes: URL? = nil, date: Date = Date()) {
        self.state = state
        self.version = version
        self.notes = notes
        self.date = date
    }

    /// 更新済みなら latest とし、途中で止まった ready は1時間で打ち切る
    public func seen(from current: String, now: Date = Date()) -> UpdateStatus {
        if let version, version.compare(current, options: .numeric) != .orderedDescending {
            return UpdateStatus(.latest, date: date)
        }
        if state == .ready, now.timeIntervalSince(date) > 3600 {
            return UpdateStatus(.available, version: version, notes: notes, date: date)
        }
        return self
    }
}

extension UpdateStatus: RawRepresentable {
    private struct Saved: Codable { var state: State, date: Date, version: String?, notes: URL? }
    public init?(rawValue: String) {
        guard let s = try? JSONDecoder().decode(Saved.self, from: Data(rawValue.utf8)) else { return nil }
        self.init(s.state, version: s.version, notes: s.notes, date: s.date)
    }
    public var rawValue: String {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return (try? e.encode(Saved(state: state, date: date, version: version, notes: notes))).map {
            String(decoding: $0, as: UTF8.self)
        } ?? ""
    }
}

extension Errand {
    /// IME 本体が動いていない場合は、システムが起動してから配信する
    public func send(to host: URL) async throws {
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false
        c.addsToRecentItems = false
        c.appleEvent = event
        try await NSWorkspace.shared.openApplication(at: host, configuration: c)
    }
}
