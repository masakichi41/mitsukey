import Testing

@testable import MitsukeyCore

/// ひらがな・カタカナ・全角・半角の変換（F6〜F10 と、候補の文字種の行で使う）
@Suite struct ScriptConversionTests {
    private static let everyHiragana = String(
        String.UnicodeScalarView((0x3041...0x3096).compactMap { Unicode.Scalar($0 as UInt32) }))

    /// ぁ〜ゖ のどのかなも、カタカナにしてからひらがなに戻すと元に戻る
    @Test func kanaRoundTrips() {
        let katakana = Self.everyHiragana.katakana
        #expect(katakana.count == Self.everyHiragana.count)
        #expect(katakana.allSatisfy { $0.isKatakanaLetter })
        #expect(katakana.hiragana == Self.everyHiragana)
    }

    @Test func knownKana() {
        #expect("きょうはゔぁいおりん".katakana == "キョウハヴァイオリン")
        #expect("キョウハヴァイオリン".hiragana == "きょうはゔぁいおりん")
    }

    /// 長音、句読点、漢字、英数字は、文字種を変えても変わらない
    @Test func otherCharactersStay() {
        #expect("こーひー、2杯 a。".katakana == "コーヒー、2杯 a。")
        #expect("コーヒー、2杯 a。".hiragana == "こーひー、2杯 a。")
    }

    /// 半角カタカナでは、濁点と半濁点が別の文字になる
    @Test func halfWidthKatakana() {
        #expect("ガギグゲゴ".halfKatakana == "ｶﾞｷﾞｸﾞｹﾞｺﾞ")
        #expect("パピプペポ".halfKatakana == "ﾊﾟﾋﾟﾌﾟﾍﾟﾎﾟ")
        #expect("ヴァイオリン".halfKatakana == "ｳﾞｧｲｵﾘﾝ")
        #expect("コーヒー、「ッ」・。".halfKatakana == "ｺｰﾋｰ､｢ｯ｣･｡")
        // 半角の無い文字はそのまま
        #expect("漢字と2ヶ月".halfKatakana == "漢字と2ヶ月")
    }

    /// 全角英字では、空白も全角にする
    @Test func fullWidthRoman() {
        #expect("Mac 2026!".fullWidth == "Ｍａｃ　２０２６！")
        #expect("かな".fullWidth == "かな")
    }

    @Test(arguments: [
        (Script.hiragana, "こーひー2はい"), (.katakana, "コーヒー2ハイ"), (.halfKatakana, "ｺｰﾋｰ2ﾊｲ"),
        (.wideRoman, "ｋｏ－ｈｉ－２ｈａｉ"), (.roman, "ko-hi-2hai"),
    ]) func eachScript(_ script: Script, _ text: String) {
        #expect(script.text(reading: "こーひー2はい", typed: "ko-hi-2hai") == text)
    }

    /// isHiragana は ゝ や濁点などの記号も含み、isHiraganaLetter は読みと1文字ずつ対応するかなだけ
    ///
    /// 取り違えると、ゝ を読みの1文字として数えたり、
    /// 記号まじりの読みをひらがなとみなさなくなったりする
    @Test func hiraganaLettersAreNarrowerThanTheBlock() {
        for c in "ぁあんゔゖ" {
            #expect(c.isHiragana, "\(c)")
            #expect(c.isHiraganaLetter, "\(c)")
        }
        for c in "ゝゞ゛゜ゟ" {
            #expect(c.isHiragana, "\(c)")
            #expect(!c.isHiraganaLetter, "\(c)")
        }
        for c in "ーア漢aａ1、" {
            #expect(!c.isHiragana, "\(c)")
            #expect(!c.isHiraganaLetter, "\(c)")
        }
    }

    /// 長音はカタカナの語の一部として扱うが、かなの文字ではない
    @Test func longVowelMarkJoinsKatakana() {
        let mark: Character = "ー"
        #expect(mark.isKatakanaLike)
        #expect(!mark.isKatakanaLetter)
        #expect(mark.hiragana == mark)
        #expect(("コ" as Character).hiragana == "こ")
    }

    /// 数字と記号は全角と半角を入れ替えられ、もう一度入れ替えると元に戻る（英字とかなは変えない）
    @Test func otherWidthOfDigitsAndSigns() {
        for value in 0x21...0x7E as ClosedRange<UInt32> {
            let c = Character(Unicode.Scalar(value)!)
            if c.isLetter {
                #expect(c.withOtherWidth == c, "\(c)")
            } else {
                #expect(c.withOtherWidth != c, "\(c)")
                #expect(c.withOtherWidth.withOtherWidth == c, "\(c)")
            }
        }
        #expect(("3" as Character).withOtherWidth == "３")
        #expect(("！" as Character).withOtherWidth == "!")
        for c in "あア漢ａ　ー〜" { #expect(c.withOtherWidth == c, "\(c)") }
    }
}
