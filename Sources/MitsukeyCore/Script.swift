/// F6〜F10 などで変換する文字種（候補の一覧では逆順に並ぶ）
public enum Script: Sendable, Equatable, CaseIterable {
    case hiragana, katakana, halfKatakana, wideRoman, roman

    func text(reading: String, typed: String) -> String {
        switch self {
        case .hiragana: reading
        case .katakana: reading.katakana
        case .halfKatakana: reading.katakana.halfKatakana
        case .wideRoman: typed.fullWidth
        case .roman: typed
        }
    }

    var name: String {
        switch self {
        case .hiragana: "ひらがな"
        case .katakana: "カタカナ"
        case .halfKatakana: "半角カタカナ"
        case .wideRoman: "全角英字"
        case .roman: "半角英字"
        }
    }
}

extension String {
    var isAllHiragana: Bool { allSatisfy(\.isHiragana) }

    public var katakana: String {
        String(
            String.UnicodeScalarView(
                unicodeScalars.map { (0x3041...0x3096).contains($0.value) ? Unicode.Scalar($0.value + 0x60)! : $0 }))
    }

    public var hiragana: String {
        String(
            String.UnicodeScalarView(
                unicodeScalars.map { (0x30A1...0x30F6).contains($0.value) ? Unicode.Scalar($0.value - 0x60)! : $0 }))
    }

    var halfKatakana: String { String(flatMap { Self.half[$0] ?? String($0) }) }
    private static let half: [Character: String] = {
        var m = Dictionary(
            uniqueKeysWithValues: zip(
                "アイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワヲンァィゥェォャュョッー・「」。、",
                "ｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜｦﾝｧｨｩｪｫｬｭｮｯｰ･｢｣｡､".map(String.init)
            ))
        for (voiced, plain) in zip("ガギグゲゴザジズゼゾダヂヅデドバビブベボヴ", "カキクケコサシスセソタチツテトハヒフヘホウ") { m[voiced] = m[plain]! + "ﾞ" }
        for (voiced, plain) in zip("パピプペポ", "ハヒフヘホ") { m[voiced] = m[plain]! + "ﾟ" }
        return m
    }()

    var fullWidth: String {
        String(
            String.UnicodeScalarView(
                unicodeScalars.map {
                    $0 == " " ? "\u{3000}" : (0x21...0x7E).contains($0.value) ? Unicode.Scalar($0.value + 0xFEE0)! : $0
                }))
    }
}

extension Character {
    /// ゝ や濁点などの記号を含む、ひらがなのブロック全体
    var isHiragana: Bool { unicodeScalars.allSatisfy { (0x3041..<0x30A0).contains($0.value) } }
    /// 読みと1文字ずつ対応する ぁ〜ゖ だけ（isHiragana より狭い）
    var isHiraganaLetter: Bool { (0x3041...0x3096).contains(v) }
    var isKatakanaLetter: Bool { (0x30A1...0x30F6).contains(v) }
    var isKatakanaLike: Bool { isKatakanaLetter || self == "ー" }
    var hiragana: Character { isKatakanaLetter ? Character(Unicode.Scalar(v - 0x60)!) : self }
    private var v: UInt32 { unicodeScalars.first!.value }

    /// 記号と数字の全角と半角を入れ替える
    var withOtherWidth: Character {
        guard let v = unicodeScalars.first?.value, unicodeScalars.count == 1, !isLetter else { return self }
        switch v {
        case 0x21...0x7E: return Character(Unicode.Scalar(v + 0xFEE0)!)
        case 0xFF01...0xFF5E: return Character(Unicode.Scalar(v - 0xFEE0)!)
        default: return self
        }
    }

    var isLatinLetter: Bool { isASCII && isLetter }
    var isBreakPunctuation: Bool { "！？「」…".contains(self) || Punctuation.isMark(self) }
    var isBracket: Bool { "「」『』（）【】［］〈〉《》〔〕｛｝“”‘’()[]{}".contains(self) }
    var isSign: Bool { !isLetter && !isNumber && !isBreakPunctuation }
}
