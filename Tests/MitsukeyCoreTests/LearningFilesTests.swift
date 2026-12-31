import Foundation
import Testing

@testable import MitsukeyCore

/// 「変換学習をリセット」で削除するファイル
@MainActor @Suite(.timeLimit(.minutes(2))) struct LearningFilesTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "mitsukey-learning-\(UUID().uuidString)")
    private func names() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }
    private func put(_ name: String) {
        FileManager.default.createFile(atPath: folder.appendingPathComponent(name).path, contents: Data("x".utf8))
    }

    /// 退避したファイル、書きかけ、旧バージョンの入力履歴も削除し、ほかのファイルは残す
    @Test func resetRemovesEverythingMitsukeyWrote() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("別のフォルダ"), withIntermediateDirectories: true)
        (LearningFiles.engine + LearningFiles.phrases + ["メモ.txt", "history.tsv.bak"]).forEach(put)
        #expect(names().count == LearningFiles.engine.count + LearningFiles.phrases.count + 3)
        LearningFiles.remove(LearningFiles.engine + LearningFiles.phrases, in: folder)
        #expect(names() == ["history.tsv.bak", "メモ.txt", "別のフォルダ"].sorted())
        #expect(
            LearningFiles.engine.contains("input.tsv") && LearningFiles.engine.contains("history.broken")
                && LearningFiles.engine.contains("history.new"))
    }

    /// PhraseStore が作るファイルは、すべて削除対象の一覧にあること
    @Test func phraseStoreWritesOnlyListedFiles() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // 読めないファイルは退避してから空で始める
        try Data([0xFF, 0xFE, 0x0A]).write(to: folder.appendingPathComponent("phrases.tsv"))
        let store = PhraseStore(delay: 0.01)
        store.open(folder.appendingPathComponent("phrases.tsv"))
        try await Task.sleep(for: .milliseconds(100))
        store.add(
            Rig.words("明日/あした の 会議/かいぎ の 資料/しりょう を 送り/おくり ます").map { Learned($0.surface, $0.reading, isChosen: false) })
        store.flush()
        put("phrases.tsv.new")
        #expect(names() == ["phrases.tsv", "phrases.tsv.broken", "phrases.tsv.new"])
        #expect(names().allSatisfy(LearningFiles.phrases.contains))
        store.clear()
        #expect(names().isEmpty)
        #expect(store.phrases == Phrases())
    }
}
