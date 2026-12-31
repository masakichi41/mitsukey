import Testing

@testable import MitsukeyCore

@Suite struct RomajiBufferTests {
    /// 「ん」の直後の nyi（にぃ）は、n を省いた yi がローマ字に無いため「んな」型の読み分けの対象にしない
    @Test func shortenedNSkipsKeysWithoutAReading() {
        var b = RomajiBuffer()
        "honk".forEach { b.insert($0) }
        b.deleteBackward()
        "nyi".forEach { b.insert($0) }
        #expect(b.kana == "ほんにぃ")
        #expect(b.otherReadings.isEmpty)
        #expect(b.otherKeys.isEmpty)
    }

    @Test func typingThroughSessionDoesNotCrash() {
        var r = Rig()
        r.type("honk")
        r.key(.backspace)
        r.type("nyi")
        #expect(r.s.reading == "ほんにぃ")
    }
}
