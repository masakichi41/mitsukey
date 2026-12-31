import Testing

@testable import MitsukeyCore

@Suite struct RomajiBufferTests {
    /// nyi（にぃ）から n を除いた yi はローマ字に無いため、「ん」の直後でも読み分けない
    @Test func shortenedNSkipsKeysWithoutAReading() {
        var b = RomajiBuffer()
        "honk".forEach { b.insert($0) }
        b.deleteBackward()
        "nyi".forEach { b.insert($0) }
        #expect(b.kana == "ほんにぃ")
        #expect(b.otherReadings.isEmpty)
        #expect(b.otherKeys.isEmpty)
        // 読み替えられなくても、n を補わなければ honnyi（ほんyい）と読まれてしまう
        #expect(b.plainKeys == "honnnyi")
        #expect(RomajiBuffer(typing: b.plainKeys, fullWidthDigits: false).kana == "ほんにぃ")
    }

    /// 読み分けは変換の依頼時に調べる（honk ⌫ nyi で異常終了していた）
    @Test func typingNyiAfterNDoesNotCrash() {
        var r = Rig()
        r.type("honk")
        r.key(.backspace)
        r.type("nyi")
        #expect(r.s.reading == "ほんにぃ")
    }
}
