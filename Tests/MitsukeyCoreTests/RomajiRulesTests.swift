import Testing

@testable import MitsukeyCore

/// 代表的なローマ字の規則
///
/// 規則の全体は AppleConformance が macOS の設定ファイルと比べるが、
/// そのファイルが無い環境では飛ばされるため、よく使う規則はここに持つ
@Suite struct RomajiRulesTests {
    private static func shown(_ keys: String) -> String {
        let b = RomajiBuffer(typing: keys, fullWidthDigits: false)
        return b.kana + b.pending
    }

    @Test(arguments: [
        // 2通りのつづりがあるかな
        ("a", "あ"), ("ka", "か"), ("shi", "し"), ("si", "し"), ("chi", "ち"), ("ti", "ち"), ("tsu", "つ"), ("tu", "つ"),
        ("fu", "ふ"), ("hu", "ふ"), ("ji", "じ"), ("zi", "じ"), ("wo", "を"), ("ga", "が"), ("di", "ぢ"), ("du", "づ"),
        ("pa", "ぱ"), ("vu", "ゔ"),
        // 拗音
        ("kya", "きゃ"), ("sha", "しゃ"), ("sya", "しゃ"), ("cha", "ちゃ"), ("tya", "ちゃ"), ("ja", "じゃ"), ("jya", "じゃ"),
        ("zya", "じゃ"), ("nyu", "にゅ"), ("ryo", "りょ"), ("hyu", "ひゅ"), ("myo", "みょ"), ("gyo", "ぎょ"), ("byu", "びゅ"),
        ("pya", "ぴゃ"),
        // 外来語の音
        ("fa", "ふぁ"), ("fi", "ふぃ"), ("thi", "てぃ"), ("dhi", "でぃ"), ("dhu", "でゅ"), ("va", "ゔぁ"), ("wi", "うぃ"),
        ("we", "うぇ"), ("tsa", "つぁ"), ("she", "しぇ"), ("che", "ちぇ"), ("je", "じぇ"), ("twu", "とぅ"), ("dwu", "どぅ"),
        ("ye", "いぇ"),
        // 小書き
        ("la", "ぁ"), ("xa", "ぁ"), ("ltu", "っ"), ("xtu", "っ"), ("ltsu", "っ"), ("lya", "ゃ"), ("xyo", "ょ"), ("lwa", "ゎ"),
        ("lka", "ヵ"), ("lke", "ヶ"),
    ]) func syllables(_ keys: String, _ kana: String) {
        #expect(Self.shown(keys) == kana)
    }

    /// 同じ子音を重ねると「っ」になる（母音と n は重ねても「っ」にならない）
    @Test(arguments: [
        ("kka", "っか"), ("tta", "った"), ("sshi", "っし"), ("ppa", "っぱ"), ("kkya", "っきゃ"), ("jja", "っじゃ"),
        ("kitte", "きって"), ("aa", "ああ"),
    ]) func doubledConsonants(_ keys: String, _ kana: String) {
        #expect(Self.shown(keys) == kana)
    }

    /// 「ん」は nn と n' のほか、子音の前の n でも入力できる
    @Test(arguments: [
        ("nn", "ん"), ("n'", "ん"), ("kanji", "かんじ"), ("sinbunsi", "しんぶんし"), ("kan'i", "かんい"),
        ("konnnitiha", "こんにちは"), ("nka", "んか"),
    ]) func syllabicN(_ keys: String, _ kana: String) {
        #expect(Self.shown(keys) == kana)
    }

    @Test(arguments: [
        ("-", "ー"), (",", "、"), (".", "。"), ("[", "「"), ("]", "」"), ("/", "・"), ("~", "〜"), ("!", "！"), ("?", "？"),
        ("zh", "←"), ("zj", "↓"), ("zk", "↑"), ("zl", "→"),
    ]) func symbols(_ keys: String, _ kana: String) {
        #expect(Self.shown(keys) == kana)
    }

    /// 続きを待っている子音は、かなにせず入力したまま見せる（文末の n も、次の文字が来るまでは n）
    @Test(arguments: ["k", "ky", "n", "sh", "ts", "ny", "kan", "kak"]) func unfinishedSyllablesStayAsTyped(
        _ keys: String
    ) {
        let b = RomajiBuffer(typing: keys, fullWidthDigits: false)
        #expect(!b.pending.isEmpty)
        #expect(b.typed == keys)
        #expect(b.kana.allSatisfy { $0.isHiraganaLetter })
        #expect(!b.hasStrayLetters)
    }

    /// かなにならない子音は英字のまま残し、続きは通常どおりかなにする（まcぼ）
    @Test(arguments: [("macbo", "まcぼ"), ("kba", "kば"), ("tcha", "tちゃ")]) func lettersThatFormNoKanaStay(
        _ keys: String, _ kana: String
    ) {
        let b = RomajiBuffer(typing: keys, fullWidthDigits: false)
        #expect(b.kana == kana)
        #expect(b.hasStrayLetters)
    }
}
