import Testing

@testable import MitsukeyCore

/// 押されたキー（KeyPress）から、操作（Key）への対応
@Suite struct KeyMapTests {
    /// JIS キーボードの ¥ と「ろ」のキー（¥ は US の \ と同じ）
    @Test(arguments: [
        (KeyPress(code: 93, base: "¥", typed: "¥"), "￥"), (KeyPress(code: 93, shift: true, base: "¥", typed: "|"), "｜"),
        (KeyPress(code: 93, option: true, base: "¥", typed: "\\"), "＼"),
        (KeyPress(code: 94, base: "_", typed: "_"), "＿"), (KeyPress(code: 94, shift: true, base: "_", typed: "_"), "_"),
        (KeyPress(code: 42, base: "\\", typed: "\\"), "￥"),
        (KeyPress(code: 42, option: true, base: "\\", typed: "«"), "＼"),
    ])
    func keysOfJISWork(_ press: KeyPress, _ shown: String) throws {
        var s = Session()
        #expect(s.handle(try #require(Key(press))).consumed)
        #expect(s.preedit.text == shown)
    }

    /// Ghostty では ⌥ が届かないため、⌃ でも操作できる（オフの場合は Apple の割り当てと同じ）
    @Test func controlKeysEditInPlace() {
        func control(_ c: Character, _ on: Bool) -> Key? {
            Key(KeyPress(code: 0, control: true, base: c), editsInPlace: on)
        }
        #expect("bfw".map { control($0, true) } == [.optionLeft, .optionRight, .optionBackspace])
        #expect("bfw".map { control($0, false) } == [.left, .right, .shiftRight])
    }

    @Test func optionKeysEditInPlace() {
        #expect(Key(KeyPress(code: 51, option: true)) == .optionBackspace)
        #expect(Key(KeyPress(code: 123, option: true)) == .optionLeft)
        #expect(Key(KeyPress(code: 124, option: true)) == .optionRight)
        #expect(Key(KeyPress(code: 123, shift: true, option: true)) == .shiftLeft)
    }

    /// 全文再変換の ⌃A は、editsInPlace がオフでも使える
    @Test func controlAReconvertsTheWholeText() {
        for on in [true, false] {
            #expect(Key(KeyPress(code: 0, control: true, base: "a"), editsInPlace: on) == .whole, "\(on)")
        }
        for c: Character in [";", "'"] {
            #expect(Key(KeyPress(code: 0, control: true, base: c), editsInPlace: true) == .script(.roman), "\(c)")
        }
    }
}
