import AppKit
import Carbon
import MitsukeyCore
import MitsukeyLink

extension IME {
    static var isFromBrew: Bool {
        ["/opt/homebrew", "/usr/local"].contains {
            FileManager.default.fileExists(atPath: "\($0)/Caskroom/\(name.lowercased())")
        }
    }

    /// 削除済みの項目が入力ソースの一覧に残るのを防ぐため、先に入力ソースを無効にする
    static func uninstall(deletesLearning: Bool) async throws {
        try check(url)
        for s in InputSources.list([kTISPropertyBundleID: id], includingDisabled: true) { TISDisableInputSource(s) }
        await quit()
        let support = SupportFolder.root
        let library = URL.homeDirectory.appending(path: "Library")
        // ランチャーは、pkg では ~/Applications、Homebrew では /Applications にインストールされる
        let openers = [URL.homeDirectory, URL(filePath: "/")].map {
            $0.appending(path: "Applications/\(Bundle.main.bundleURL.lastPathComponent)")
        }
        let updater = Helper.updater.id(of: id)
        let updates = ["Caches/\(id)", "Caches/\(updater)", "HTTPStorages/\(updater)"].map {
            library.appending(path: $0)
        }
        // 手動で配置したモデルは削除しない
        let extra = openers + updates + [HealthLog.folder] + (deletesLearning ? [LearningFiles.folder] : [])
        for u in extra where FileManager.default.fileExists(atPath: u.path) {
            try FileManager.default.trashItem(at: u, resultingItemURL: nil)
        }
        if (try? FileManager.default.contentsOfDirectory(atPath: support.path))?.isEmpty == true {
            try FileManager.default.trashItem(at: support, resultingItemURL: nil)
        }
        if deletesLearning {
            store.removePersistentDomain(forName: id)
            UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
        }
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        NSApp.terminate(nil)
    }
}
