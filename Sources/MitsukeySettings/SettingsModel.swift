import AppKit
import Carbon
import MitsukeyCore
import MitsukeyLink

/// 記録と辞書はファイルから読み取るだけで、変更は IME 本体に依頼する
@Observable final class SettingsModel {
    /// fresh は、この画面で追加した直後の状態
    enum Source { case missing, waiting, denied, fresh, added }
    private(set) var source = IME.isEnabled ? Source.added : .missing
    var isAdded: Bool { source == .fresh || source == .added }
    private var tries = 0
    private(set) var events: [HealthEvent] = []
    private(set) var tally = TallyBook()
    private(set) var learned: [WordEntry] = []
    private(set) var dictionary: [WordEntry] = []
    var failure: String?

    private let health = HealthReader(), learning = LearnedWords(), words = UserDictionary()

    init() {
        health.onUpdate = { [weak self] in
            self.map { ($0.events, $0.tally) = ($0.health.events, $0.health.tally) }
        }
        learning.onUpdate = { [weak self] in self.map { $0.learned = $0.learning.items } }
        words.onUpdate = { [weak self] in self.map { $0.dictionary = $0.words.words.map { WordEntry($0) } } }
        // 最初に開くタブの判定に使うため、ウィンドウの表示前に読み込む
        health.reload()
        learning.reload()
        words.open()
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String), object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self.map {
                    $0.look()
                    // 許可せずに戻った場合は、タイムアウトを待たずに再試行できるようにする
                    if $0.source == .waiting { $0.source = .denied }
                    $0.health.reload()
                    $0.learning.reload()
                }
            }
        }
    }

    func add() {
        source = .waiting
        tries += 1
        Task { [now = tries] in
            if await IME.enable() { look() } else if now == tries, source == .waiting { source = .denied }
        }
    }

    /// 入力ソースの追加と削除を状態に反映する
    private func look() {
        guard IME.isEnabled != isAdded else { return }
        guard !isAdded else {
            source = .missing
            return
        }
        source = tries > 0 ? .fresh : .added
        guard source == .fresh else { return }
        // 許可の操作に使ったシステム設定から、この画面に戻す
        NSApp.activate()
        IME.touch()
    }

    func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(IME.name) 診断情報.json"
        panel.begin { [events, tally] r in
            guard r == .OK, let url = panel.url else { return }
            let engine = EngineKind.current(in: IME.store)
            let data = Diagnostics.make(
                name: IME.name, version: IME.version, engine: engine, events: events, tally: tally)
            // 作成に失敗すると空になるため、空のファイルを書き出さない
            guard !data.isEmpty else {
                self.failure = "診断情報を作成できませんでした"
                return
            }
            do { try data.write(to: url) } catch { self.failure = error.localizedDescription }
        }
    }

    func ask(_ errand: Errand) { attempt { try await IME.ask(errand) } }
    func attempt(_ work: @escaping () async throws -> Void) {
        Task { do { try await work() } catch { failure = error.localizedDescription } }
    }
}
