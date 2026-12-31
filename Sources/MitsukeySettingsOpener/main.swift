// Spotlight やアプリの一覧から設定アプリを開くためのランチャー（~/Applications に置く）
// アップデートの対象外のため、IME 本体に同梱した設定アプリを開くだけにする
import AppKit

let app = NSApplication.shared
let settings = URL.homeDirectory.appending(path: Bundle.main.object(forInfoDictionaryKey: "Opens") as? String ?? "")
Task {
    do {
        // 存在しないパスを開くと、システムのエラーも表示される
        guard try settings.checkResourceIsReachable() else { throw CocoaError(.fileNoSuchFile) }
        try await NSWorkspace.shared.openApplication(at: settings, configuration: .init())
    } catch {
        let alert = NSAlert()
        alert.messageText = "Mitsukeyを開けません"
        alert.informativeText = "Mitsukeyが見つからないかバージョンが古くなっています。再インストールしてください。使用しない場合はこのアプリをゴミ箱に入れてください。"
        NSApp.activate()
        alert.runModal()
    }
    exit(0)
}
app.run()
