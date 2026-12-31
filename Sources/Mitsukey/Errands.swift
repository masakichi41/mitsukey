import AppKit
import MitsukeyCore
import MitsukeyLink
import Security

/// 設定アプリとアップデーターからの要求を処理する
final class Errands: NSObject {
    static let shared = Errands()

    /// 設定アプリとアップデーターは、IME 本体と同時に更新されるよう同梱する
    /// 不具合で入力まで止まるのを防ぐため、プロセスは分ける
    private static func helper(_ name: String) -> URL? { Updates.helper(name, in: Bundle.main.bundleURL) }

    static func openSettings() {
        if let settings = helper("Settings") {
            NSWorkspace.shared.openApplication(at: settings, configuration: .init())
        }
    }

    /// 起動のきっかけになった Apple Event も受け取るため、NSApplication の実行前に呼ぶ
    func listen() {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(received(_:reply:)), forEventClass: Errand.eventClass,
            andEventID: Errand.eventID)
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
        }
    }

    @objc private func received(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        switch Errand(event) {
        // Apple Event はどのアプリからも送れるため、設定アプリ以外からの場合は確認する
        case .resetLearning: if Self.isFrom("Settings", event) { Self.resetLearning() } else { Self.confirmReset() }
        case .showKeys: Self.showKeys()
        case .readDictionary: Shared.words.retry()
        case .requestExit:
            guard Self.isFrom("Updater", event) else { return }
            // 確認画面をクリックせずに操作した場合は、変換中の文が残っている
            InputController.commitActive()
            Renewal.shared.requestExit(.asked)
        case .forget(let word):
            if Self.isFrom("Settings", event) {
                Shared.engine.forget(word)
                Shared.phrases.forget(word)
            }
        case .restore(let word):
            if Self.isFrom("Settings", event) {
                Shared.engine.restore(word)
                Shared.phrases.restore(word)
            }
        case nil: break
        }
    }

    /// 送信元が、IME 本体に同梱したアプリと同一かを検証する
    /// 監査トークンはシステムが付与するため偽装できない
    private static func isFrom(_ name: String, _ event: NSAppleEventDescriptor) -> Bool {
        var sender: SecCode?
        var inside: SecStaticCode?
        var info: CFDictionary?
        var same: SecRequirement?
        guard let token = event.attributeDescriptor(forKeyword: AEKeyword(keySenderAuditTokenAttr))?.data,
            let app = helper(name),
            SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: token] as CFDictionary, [], &sender)
                == errSecSuccess, let sender,
            SecStaticCodeCreateWithPath(app as CFURL, [], &inside) == errSecSuccess, let inside,
            SecCodeCopySigningInformation(inside, [], &info) == errSecSuccess,
            let hash = (info as? [CFString: Any])?[kSecCodeInfoUnique] as? Data,
            SecRequirementCreateWithString(
                "cdhash H\"\(hash.map { String(format: "%02x", $0) }.joined())\"" as CFString, [], &same)
                == errSecSuccess
        else { return false }
        return SecCodeCheckValidity(sender, [], same) == errSecSuccess
    }

    /// 文面は Apple 日本語入力に合わせる
    static func confirmReset() {
        guard NSApp.modalWindow == nil else { return }
        let alert = NSAlert()
        alert.messageText = "変換学習をリセットしますか?"
        alert.informativeText = "入力と変換の履歴を削除して初期状態に戻します"
        alert.addButton(withTitle: "リセット").hasDestructiveAction = true
        alert.addButton(withTitle: "キャンセル")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { resetLearning() }
    }

    private static func resetLearning() {
        Shared.engine.forgetLearning()
        Shared.phrases.clear()
    }
    static func showKeys() { Shared.keys.show(Settings.bindings, editsInPlace: Settings.editsInPlace) }
}
