import AppKit

/// 取り消せない操作の確認ダイアログ
enum Confirm {
    static func restart() async -> Bool {
        await sheet("変換を再起動しますか?", "入力中の文字は失われます", "再起動", isDestructive: false) != nil
    }
    static func reset() async -> Bool {
        await sheet("変換学習をリセットしますか?", "この操作は取り消せません", "リセット", isDestructive: true) != nil
    }

    /// キャンセルした場合は nil、続行する場合は変換学習も削除するかどうか
    static func uninstall(isFromBrew: Bool) async -> Bool? {
        // Homebrew の管理情報は残るため、ユーザーに削除を案内する（アプリの削除後でも実行できる）
        let note = isFromBrew ? "アンインストール後にターミナルで“brew uninstall \(IME.name.lowercased())”を実行してください" : ""
        return await sheet("アンインストールしますか?", note, "アンインストール", isDestructive: true, option: "変換学習も削除")
    }

    /// キャンセルした場合は nil、続行する場合はチェックボックスの状態
    private static func sheet(_ title: String, _ note: String, _ ok: String, isDestructive: Bool, option: String? = nil)
        async -> Bool?
    {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return nil }
        let a = NSAlert()
        a.messageText = title
        if !note.isEmpty { a.informativeText = note }
        a.addButton(withTitle: ok).hasDestructiveAction = isDestructive
        a.addButton(withTitle: "キャンセル")
        if let option {
            a.showsSuppressionButton = true
            a.suppressionButton?.title = option
        }
        guard await a.beginSheetModal(for: window) == .alertFirstButtonReturn else { return nil }
        return a.suppressionButton?.state == .on
    }
}
