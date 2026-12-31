import Testing

@testable import MitsukeyCore

/// 漢字やカタカナが、読みのどの範囲に当たるか
///
/// この範囲で、入力途中にどの漢字を表示するかを決める
/// ずれると、読みを入力し終えていない漢字が表示されたり、削除で別の漢字が消えたりする
@Suite struct AlignerTests {
    private static func units(_ surface: String, _ reading: String, offset: Int = 0) -> [String] {
        Aligner.units(surface, reading, offset: offset).map { "\($0.surface) \($0.start)..<\($0.end)" }
    }

    /// 送りがなや助詞は、漢字の範囲に含めない
    @Test(arguments: [
        ("食べました", "たべました", ["食 0..<1"]), ("今日", "きょう", ["今日 0..<3"]),
        ("お茶の水", "おちゃのみず", ["茶 1..<3", "水 4..<6"]), ("取り扱い", "とりあつかい", ["取 0..<1", "扱 2..<5"]),
        ("日々", "ひび", ["日々 0..<2"]), ("行く。", "いく。", ["行 0..<1"]),
    ]) func kanji(_ surface: String, _ reading: String, _ expected: [String]) {
        #expect(Self.units(surface, reading) == expected)
    }

    /// カタカナは長音を含めて1つにまとめ、ひらがなと隣り合えば別にする
    @Test(arguments: [
        ("コーヒー", "こーひー", ["コーヒー 0..<4"]), ("コーヒーを", "こーひーを", ["コーヒー 0..<4"]),
        ("お茶とケーキ", "おちゃとけーき", ["茶 1..<3", "ケーキ 4..<7"]), ("東京タワー", "とうきょうたわー", ["東京 0..<5", "タワー 5..<8"]),
    ]) func katakana(_ surface: String, _ reading: String, _ expected: [String]) {
        #expect(Self.units(surface, reading) == expected)
    }

    /// かなのままの語には、表示を判定する対象が無い
    @Test func kanaOnlyHasNoUnits() {
        #expect(Self.units("きょう", "きょう").isEmpty)
        #expect(Self.units("。", "。").isEmpty)
    }

    /// 読みと対応が取れない語は、語の全体を1つとして扱う（英単語、読みと違うかなを含む語）
    @Test(arguments: [
        ("GitHub", "github", ["GitHub 0..<6"]), ("今日は", "きょうわ", ["今日は 0..<4"]), ("々", "どう", ["々 0..<2"]),
        ("😀", "えがお", ["😀 0..<3"]),
    ]) func unalignedWordsAreWhole(_ surface: String, _ reading: String, _ expected: [String]) {
        #expect(Self.units(surface, reading) == expected)
    }

    /// 文の途中の語は、文の先頭から数えた位置で返す
    @Test func offsetShiftsTheRange() {
        #expect(Self.units("公園", "こうえん", offset: 4) == ["公園 4..<8"])
        #expect(Self.units("コーヒー", "こーひー", offset: 2) == ["コーヒー 2..<6"])
        #expect(Self.units("😀", "えがお", offset: 2) == ["😀 2..<5"])
    }
}
