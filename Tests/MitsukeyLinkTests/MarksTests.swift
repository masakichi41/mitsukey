import Foundation
import MitsukeyCore
import MitsukeyTestSupport
import Testing

@testable import MitsukeyLink

/// 数字の幅と句読点の種類の設定（Apple の日本語入力の設定に合わせるかどうかを選べる）
@Suite struct MarksTests {
    private let temp = TempFolder()

    /// 未保存の項目は Apple の初期値（数字は全角、句読点は「、。」）、設定自体が無ければ半角にする
    @Test func followsApple() throws {
        let own = temp.defaults("own")
        let apple = temp.defaults("apple")
        func now() -> (Bool, Punctuation) {
            let m = Marks(own, apple: apple)
            return (m.fullWidthDigits, m.punctuation)
        }
        #expect(now() == (false, .standard))
        apple.set(1, forKey: "JIMPrefVersionKey")
        #expect(now() == (true, .standard))
        // 旧バージョンから移行した場合は false が書き込まれ、半角と「、。」のまま
        own.set(false, forKey: Switch.digitsFromApple.key)
        own.set(false, forKey: Switch.punctuationFromApple.key)
        #expect(now() == (false, .standard))
        own.set(3, forKey: Punctuation.key)
        #expect(now() == (false, .both))
        own.set(true, forKey: Switch.digitsFromApple.key)
        own.set(true, forKey: Switch.punctuationFromApple.key)
        #expect(now() == (true, .standard))
        apple.set(false, forKey: AppleInput.digitsKey)
        apple.set(1, forKey: AppleInput.punctuationKey)
        #expect(now() == (false, .comma))
        // 未知の値は標準の句読点にする
        apple.set(9, forKey: AppleInput.punctuationKey)
        #expect(now() == (false, .standard))
        // 句読点だけ独自の設定にした場合
        own.set(false, forKey: Switch.punctuationFromApple.key)
        #expect(now() == (false, .both))
    }
}
