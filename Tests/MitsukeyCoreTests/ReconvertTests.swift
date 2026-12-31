import Testing

@testable import MitsukeyCore

/// クライアントで選択した文字列の再変換
@Suite struct ReconvertTests {
    /// 読みを推定できなかった語だけの選択は、文節にならないため再変換しない
    @Test func ignoresWordsWithoutReading() {
        var s = Session()
        #expect(s.reconvert([Word("→", "")], left: "") == [])
        #expect(s.isEmpty)
        #expect(s.popup == nil)
    }
}
