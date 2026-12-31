import Foundation
import MitsukeyCore

/// 再変換のために、確定済みの文字列から読みを推定する
enum TextReading {
    static let limit = 40

    static func words(_ text: String) -> [Word]? {
        guard !text.isEmpty, text.count <= limit, !text.contains(where: \.isNewline) else { return nil }
        let whole = text as NSString
        let tokens = CFStringTokenizerCreate(
            nil, whole, CFRange(location: 0, length: whole.length), kCFStringTokenizerUnitWordBoundary,
            Locale(identifier: "ja") as CFLocale)
        var words: [Word] = []
        var at = 0
        // 空白などは語として返らないため、そのまま補う
        func fill(to end: Int) {
            if at < end {
                let s = whole.substring(with: NSRange(location: at, length: end - at))
                words.append(Word(s, s))
            }
        }
        while CFStringTokenizerAdvanceToNextToken(tokens) != [] {
            let r = CFStringTokenizerGetCurrentTokenRange(tokens)
            let surface = whole.substring(with: NSRange(location: r.location, length: r.length))
            fill(to: r.location)
            at = r.location + r.length
            // かなだけの語は、「コーヒー」が「こおひい」になるのを防ぐため、そのまま読みにする
            let isPlain = surface.unicodeScalars.allSatisfy {
                $0.isASCII || (0x3000...0x30FF).contains($0.value) || (0xFF00...0xFFEF).contains($0.value)
            }
            let latin =
                isPlain
                ? nil
                : CFStringTokenizerCopyCurrentTokenAttribute(tokens, kCFStringTokenizerAttributeLatinTranscription)
                    as? String
            words.append(Word(surface, latin?.applyingTransform(.latinToHiragana, reverse: false) ?? surface.hiragana))
        }
        fill(to: whole.length)
        return words
    }
}
