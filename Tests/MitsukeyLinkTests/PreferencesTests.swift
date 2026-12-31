import Foundation
import MitsukeyCore
import MitsukeyTestSupport
import Testing

@testable import MitsukeyLink

/// IME 本体と設定アプリが共有する設定
@Suite struct PreferencesTests {
    private let temp = TempFolder()
    /// キーの名前が変わると、ユーザーの設定が既定値に戻る
    @Test func keysAndInitialValuesStay() {
        #expect(
            Switch.all.map(\.key) == [
                "predicts", "fixesTypos", "showsNotes", "showsEmoji", "usesDictionary", "fullWidthDigits",
                "digitsFromApple", "punctuationFromApple", "isPrivate", "marksClause", "editsInPlace",
                "checksForUpdates",
            ])
        #expect(
            Switch.all.map(\.initial) == [true, true, true, true, true, false, true, true, false, true, true, true])
        #expect(EngineKind.key == "engine")
        #expect(Punctuation.key == "punctuation")
        #expect(EngineKind.allCases.map(\.rawValue) == ["nano", "medium"])
    }

    @Test func readsWhatTheOtherSideWrote() throws {
        // 同じ場所を指す2つの UserDefaults（パスを指定すると、
        // ~/Library/Preferences に書き込まれない）
        let store = temp.defaults("a")
        let other = temp.defaults("a")
        #expect(Switch.predicts.isOn(in: store))
        #expect(!Switch.isPrivate.isOn(in: store))
        other.set(false, forKey: Switch.predicts.key)
        other.set(true, forKey: Switch.isPrivate.key)
        #expect(!Switch.predicts.isOn(in: store))
        #expect(Switch.isPrivate.isOn(in: store))
        // 旧設定の suggests がオフなら、分割後の predicts と fixesTypos も既定でオフにする
        other.set(false, forKey: "suggests")
        #expect(!Switch.fixesTypos.isOn(in: store))
        #expect(!Switch.fixesTypos.initial(in: store))
        #expect(Switch.showsNotes.isOn(in: store))
        #expect(Switch.showsEmoji.isOn(in: store))
        other.set(true, forKey: Switch.predicts.key)
        #expect(Switch.predicts.isOn(in: store))
        #expect(!Switch.fixesTypos.isOn(in: store))
    }

    /// 未知のイベントは無視する
    @Test func errandsSurviveTheTrip() {
        for e in [
            Errand.resetLearning, .showKeys, .readDictionary, .forget(Word("帰館", "きかん")), .restore(Word("🙏", "ごめん")),
        ] { #expect(Errand(e.event) == e) }
        let unknown = NSAppleEventDescriptor(
            eventClass: Errand.eventClass, eventID: Errand.eventID, targetDescriptor: nil, returnID: -1,
            transactionID: 0)
        #expect(Errand(unknown) == nil)
        unknown.setParam(NSAppleEventDescriptor(string: "https://example.com"), forKeyword: keyDirectObject)
        #expect(Errand(unknown) == nil)
    }
}
