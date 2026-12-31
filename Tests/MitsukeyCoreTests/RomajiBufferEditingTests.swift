import MitsukeyTestSupport
import Testing

@testable import MitsukeyCore

/// かなを編集しても、入力したキーとかなの対応が保たれること
///
/// キーは、半角英字への変換（F10）や、英語まじりの変換で変換エンジンに送る読みとして使う
@Suite struct RomajiBufferEditingTests {
    private static func typing(_ keys: String) -> RomajiBuffer { RomajiBuffer(typing: keys, fullWidthDigits: false) }
    /// かなと、続きを待っている子音
    private static func shown(_ b: RomajiBuffer) -> String { b.kana + b.pending }
    /// 途中で止めても、かなになり切る入力
    private static let syllables = ["ka", "kya", "tta", "nn", "a", "sha", "ltu", "-", "si", "nya", "wo"]

    /// 何を入力しても、入力したキーの列をそのまま取り出せる（大文字や URL
    /// で英字に切り替わった後も）
    @Test func typedKeysAreKept() {
        let keys = Array("aiueokstnhmyrwgzdbpcfjlqvx'-,.[]/1234567890:KGT ")
        var dice = Dice(seed: 20_261_231)
        for _ in 0..<2000 {
            let typed = String((0..<(1 + dice.roll(12))).map { _ in keys[dice.roll(keys.count)] })
            #expect(Self.typing(typed).typed == typed)
        }
    }

    /// カーソルの移動と、その位置での入力と削除が、かなの列に対する挿入と削除になる
    @Test func editsHappenAtTheCursor() {
        var dice = Dice(seed: 1225)
        for _ in 0..<2000 {
            var b = RomajiBuffer()
            var kana: [Character] = []
            var cursor = 0
            var trace: [String] = []
            for _ in 0..<(1 + dice.roll(12)) {
                switch dice.roll(6) {
                case 0:
                    let d = dice.roll(7) - 3
                    b.moveCursor(by: d)
                    // 端を越える移動は端で止まる
                    cursor = max(0, min(kana.count, cursor + d))
                    trace.append("移動\(d)")
                case 1:
                    b.deleteBackward()
                    // 先頭での削除は何も消さない
                    if cursor > 0 {
                        kana.remove(at: cursor - 1)
                        cursor -= 1
                    }
                    trace.append("削除")
                case 2:
                    b.moveCursorToStart()
                    cursor = 0
                    trace.append("先頭")
                case 3:
                    b.moveCursorToEnd()
                    cursor = kana.count
                    trace.append("末尾")
                default:
                    let keys = Self.syllables[dice.roll(Self.syllables.count)]
                    let added = Array(Self.typing(keys).kana)
                    keys.forEach { b.insert($0) }
                    kana.insert(contentsOf: added, at: cursor)
                    cursor += added.count
                    trace.append(keys)
                }
            }
            #expect(b.kana == String(kana), "\(trace)")
            #expect(b.cursor == cursor, "\(trace)")
            #expect(b.isCursorAtEnd == (cursor == kana.count), "\(trace)")
        }
    }

    /// 「きゃ」の途中にカーソルを置いても、かなは変わらず、キーは同じかなとして読める
    @Test func cursorInsideASyllableKeepsTheKeysReadable() {
        var b = Self.typing("kyaku")
        b.moveCursor(by: -2)
        #expect(b.cursor == 1)
        #expect(b.kana == "きゃく")
        #expect(Self.typing(b.typed).kana == "きゃく")
        var dice = Dice(seed: 11)
        for _ in 0..<1000 {
            let keys = (0..<(1 + dice.roll(6))).map { _ in Self.syllables[dice.roll(Self.syllables.count)] }.joined()
            var moved = Self.typing(keys)
            for _ in 0..<(1 + dice.roll(4)) { moved.moveCursor(by: dice.roll(9) - 4) }
            #expect(moved.kana == Self.typing(keys).kana, "\(keys)")
            #expect(Self.typing(moved.typed).kana == moved.kana, "\(keys) → \(moved.typed)")
        }
    }

    /// 削除で残ったかなは、キーを打ち直しても同じかなになる
    ///
    /// 「きゃ」の「ゃ」を消した「き」が kya のままだったり、
    /// 「った」の「た」を消した「っ」が t のままだったりすると、
    /// 続けて入力した文字とつながって別のかなになる
    @Test func deletingRespellsWhatIsLeft() {
        var b = Self.typing("kya")
        b.deleteBackward()
        #expect(b.kana == "き")
        #expect(b.typed == "ki")
        b = Self.typing("tta")
        b.deleteBackward()
        "ta".forEach { b.insert($0) }
        #expect(b.kana == "った")
        b = Self.typing("kanka")
        b.deleteBackward()
        "a".forEach { b.insert($0) }
        #expect(b.kana == "かんあ")

        var dice = Dice(seed: 99)
        for _ in 0..<2000 {
            var edited = RomajiBuffer()
            var trace = ""
            for _ in 0..<(1 + dice.roll(14)) {
                if dice.roll(4) == 0 {
                    edited.deleteBackward()
                    trace += "⌫"
                } else {
                    let keys = Self.syllables[dice.roll(Self.syllables.count)]
                    keys.forEach { edited.insert($0) }
                    trace += keys
                }
            }
            #expect(Self.shown(Self.typing(edited.typed)) == Self.shown(edited), "\(trace) → \(edited.typed)")
        }
    }

    /// 入力途中の子音は、かなより先に消える
    @Test func deletingRemovesTheUnfinishedConsonantFirst() {
        var b = Self.typing("kak")
        b.deleteBackward()
        #expect(Self.shown(b) == "か")
        b.deleteBackward()
        #expect(b.isEmpty)
        // 空のときの削除は何もしない
        b.deleteBackward()
        #expect(b.isEmpty)
    }

    /// 大文字で始めた英字をすべて消したら、かなの入力に戻る
    @Test func emptyingLeavesLatin() {
        var b = Self.typing("Git")
        #expect(b.kana == "Git")
        "ka".forEach { b.insert($0) }
        #expect(b.kana == "Gitka")
        for _ in 0..<5 { b.deleteBackward() }
        #expect(b.isEmpty)
        "ka".forEach { b.insert($0) }
        #expect(b.kana == "か")
    }

    /// 確定や変換の前に、文末の n は「ん」にし、ほかの子音は英字として残す
    @Test func flushSettlesTheUnfinishedConsonant() {
        var n = Self.typing("kan")
        n.flush()
        #expect(n.kana == "かん")
        #expect(n.pending.isEmpty)
        #expect(!n.hasStrayLetters)
        #expect(n.typed == "kan")
        var k = Self.typing("kak")
        k.flush()
        #expect(k.kana == "かk")
        #expect(k.hasStrayLetters)
        // 英単語の途中かもしれない n は、「ん」にしない
        var english = Self.typing("kan")
        english.flush(keepsN: true)
        #expect(english.kana == "かn")
    }

    /// 文節ごとに切り分けても、かなは欠けも重なりもしない（「きゃ」の途中で切っても）
    @Test func splittingKeepsEveryKana() {
        var dice = Dice(seed: 7)
        for _ in 0..<2000 {
            let keys = (0..<(1 + dice.roll(6))).map { _ in Self.syllables[dice.roll(Self.syllables.count)] }.joined()
            let b = Self.typing(keys)
            let kana = Array(b.kana)
            let first = dice.roll(kana.count + 1)
            let second = dice.roll(kana.count - first + 1)
            let parts = b.split([first, second, kana.count - first - second])
            #expect(
                parts.map(\.kana) == [
                    String(kana[..<first]), String(kana[first..<(first + second)]), String(kana[(first + second)...]),
                ], "\(keys) \(first) \(second)")
            #expect(b.keystrokes(in: first..<(first + second)) == parts[1].typed, "\(keys) \(first) \(second)")
        }
    }

    /// 先頭の文節を確定しても、続きを待っている子音は残りの側に付く
    @Test func removingTheFirstClauseKeepsTheUnfinishedConsonant() {
        var b = Self.typing("kyouhak")
        let head = b.removeFirst(3)
        #expect(head.kana == "きょう")
        #expect(head.typed == "kyou")
        #expect(head.pending.isEmpty)
        #expect(b.kana == "は")
        #expect(b.pending == "k")
        #expect(b.typed == "hak")
    }
}
