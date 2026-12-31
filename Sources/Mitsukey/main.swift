import AppKit
import InputMethodKit

if Tools.run(CommandLine.arguments) { exit(0) }
guard let name = Bundle.main.infoDictionary?["InputMethodConnectionName"] as? String,
    let server = IMKServer(name: name, bundleIdentifier: Bundle.main.bundleIdentifier)
else {
    NSLog("Mitsukey: 入力ソースとして起動できません")
    exit(1)
}
Shared.engine.start(Settings.link)
Shared.openPhrases()
Shared.openWords()
Errands.shared.listen()
SettingsObserver.shared.listen()
Renewal.shared.start()
// アップデートやログアウトで終了するときに未保存の分を書き込み、応答がなければ1秒で打ち切る
NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) {
    _ in MainActor.assumeIsolated { Shared.flush() }
}
signal(SIGTERM, SIG_IGN)
let stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
stop.setEventHandler {
    DispatchQueue.main.async {
        Shared.flush()
        exit(0)
    }
    sleep(1)
    _exit(0)
}
stop.resume()
Shared.panel.prepare()
Composer.prepare()
// 最初の候補で待たせないよう、辞書を読み込んでおく
// 非公開関数を呼ぶため、表示しない設定では触れない
if Settings.isOn(.showsNotes) { SystemDictionary.queue.async { _ = SystemDictionary.entries(.init("辞書", "じしょ")) } }
withExtendedLifetime(server) { NSApplication.shared.run() }
