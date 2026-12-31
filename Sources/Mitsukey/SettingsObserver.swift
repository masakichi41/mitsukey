import AppKit
import MitsukeyCore
import MitsukeyLink

/// 設定アプリと入力メニュー、Apple 日本語入力での設定の変更を、入力中の IME 本体に反映する
final class SettingsObserver: NSObject {
    static let shared = SettingsObserver()

    func listen() {
        // UserDefaults の KVO は、別プロセスからの変更も検知できる
        for key in Switch.all.map(\.key) + [EngineKind.key, Punctuation.key, KeyBindings.key] {
            UserDefaults.standard.addObserver(self, forKeyPath: key, context: nil)
        }
        for key in [AppleInput.digitsKey, AppleInput.punctuationKey] {
            AppleInput.store.addObserver(self, forKeyPath: key, context: nil)
        }
    }

    nonisolated override func observeValue(
        forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        DispatchQueue.main.async {
            Settings.reloadBindings()
            InputController.reload()
            // 起動後に「辞書を表示」をオンにした場合も、最初の候補で待たせない
            if keyPath == Switch.showsNotes.key, Settings.isOn(.showsNotes) { SystemDictionary.warmUp() }
        }
    }
}
