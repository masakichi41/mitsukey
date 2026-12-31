import AppKit
import MitsukeyCore
import MitsukeyLink
import SwiftUI

@main struct SettingsApp: App {
    @NSApplicationDelegateAdaptor private var renewer: Renewer
    @State private var model = SettingsModel()

    var body: some Scene {
        Window(Bundle.main.localizedInfoDictionary?["CFBundleName"] as? String ?? IME.name, id: "settings") {
            SettingsView().environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        // 高さは WindowFit で変更する
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .help) { Button("診断情報を書き出す…") { model.exportDiagnostics() } }
        }
    }
}

final class Renewer: NSObject, NSApplicationDelegate {
    func applicationDidBecomeActive(_ notification: Notification) { IME.renewIfReplaced() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        IME.renewIfReplaced()
        return true
    }
}
