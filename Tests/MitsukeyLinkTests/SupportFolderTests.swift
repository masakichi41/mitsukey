import Foundation
import Testing

@testable import MitsukeyCore
@testable import MitsukeyLink

/// 保存先が変わると、学習内容や記録が引き継がれなくなる
@Suite struct SupportFolderTests {
    private let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].path

    @Test func foldersStayWhereTheyWere() {
        #expect(SupportFolder.root.path == support + "/Mitsukey")
        #expect(LearningFiles.folder.path == support + "/Mitsukey/Learning")
        #expect(HealthLog.folder.path == support + "/Mitsukey/Health")
        #expect(SupportFolder.models.path == support + "/Mitsukey/Models")
    }

    @Test func writesPrivately() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mitsukey-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "nested/note.tsv")
        try SupportFolder.write("a\n", to: file)
        try SupportFolder.write("b\n", to: file)
        #expect(try String(contentsOf: file, encoding: .utf8) == "b\n")
        let mode = try FileManager.default.attributesOfItem(atPath: file.deletingLastPathComponent().path)
        #expect(mode[.posixPermissions] as? Int == 0o700)
    }

    @Test func helperIDsFollowTheHost() {
        #expect(Helper.settings.id(of: AppID.host) == "dev.masakichi41.inputmethod.Mitsukey.Settings")
        #expect(Helper.updater.id(of: AppID.host) == "dev.masakichi41.inputmethod.Mitsukey.Updater")
        #expect(EngineClient.service == "dev.masakichi41.inputmethod.Mitsukey.Engine")
    }
}
