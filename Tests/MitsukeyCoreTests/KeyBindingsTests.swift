import Foundation
import Testing

@testable import MitsukeyCore

@Suite struct KeyBindingsTests {
    private func press(
        _ c: Character, control: Bool = true, option: Bool = false, shift: Bool = false, command: Bool = false
    ) -> KeyPress {
        KeyPress(code: .max, shift: shift, control: control, option: option, command: command, base: c, typed: c)
    }
    private func key(_ p: KeyPress, _ b: KeyBindings, inPlace: Bool = true) -> Key? {
        Key(p, bindings: b, editsInPlace: inPlace)
    }

    @Test func initialKeysStay() {
        let b = KeyBindings()
        #expect(KeyAction.allCases.map { b[$0]!.label } == ["⌃A", "⌃B", "⌃F", "⌃W", "⌃J", "⌃K", "⌃L", "⌃;", "⌃⇧R"])
        #expect(b.saved.isEmpty)
        #expect(
            "abfwjkl;".map { key(press($0), b) } == [
                .whole, .optionLeft, .optionRight, .optionBackspace, .script(.hiragana), .script(.katakana),
                .script(.wideRoman), .script(.roman),
            ])
        #expect("abfw".map { key(press($0), b, inPlace: false) } == [.whole, .left, .right, .shiftRight])
        #expect(b.action(for: press("r", shift: true)) == .reconvert)
        #expect(b.action(for: press("r")) == nil)
    }

    /// 割り当てを外したキーは、Apple の割り当てに戻さず何もしない
    @Test func freedKeysDoNothing() {
        var b = KeyBindings()
        b[.whole] = "control+g"
        b[.hiragana] = "f5"
        b[.back] = "option+h"
        b[.katakana] = nil
        for inPlace in [true, false] { #expect("ajk".map { key(press($0), b, inPlace: inPlace) } == [nil, nil, nil]) }
        #expect(key(press("b"), b) == nil)
        #expect(key(press("g"), b) == .whole)
        #expect(key(press("h", control: false, option: true), b) == .optionLeft)
        #expect(key(KeyPress(code: 96), b) == .script(.hiragana))
        // editsInPlace がオフなら、編集用の操作は新しいキーでも無効（全文再変換は有効）
        #expect(key(press("h", control: false, option: true), b, inPlace: false) != .optionLeft)
        #expect(key(press("g"), b, inPlace: false) == .whole)
        // ほかのキーは変わらない
        #expect(key(press("h"), b) == .backspace)
        #expect(key(press("'"), b) == .script(.roman))
        #expect(key(KeyPress(code: 97), b) == .script(.hiragana))
        #expect(key(press("a", control: false), b) == .char("a"))
    }

    @Test func freedKeysKeepTheText() {
        var b = KeyBindings()
        b[.whole] = nil
        var r = Rig("今日/きょう は")
        r.s.options.editsInPlace = true
        r.type("kyouha")
        #expect(Key(press("a"), bindings: b, editsInPlace: true) == nil)
        #expect(r.shown == "今日は")
    }

    /// 変更できないキーに割り当てた場合は、割り当てを優先する
    @Test func assignedKeysComeFirst() {
        var b = KeyBindings()
        b[.deleteClause] = "control+h"
        b[.roman] = "option+left"
        b[.reconvert] = "control+m"
        #expect(key(press("h"), b) == .optionBackspace)
        #expect(key(KeyPress(code: 123, option: true), b) == .script(.roman))
        #expect(key(press("m"), b) == nil)
        #expect(b.action(for: press("m")) == .reconvert)
        #expect(key(KeyPress(code: 51), b) == .backspace)
    }

    @Test func tellsConflicts() {
        var b = KeyBindings()
        #expect(b.conflict("control+b", for: .whole) == .action(.back))
        #expect(b.conflict("control+a", for: .whole) == nil)
        #expect(b.conflict("control+g", for: .whole) == nil)
        #expect(b.conflict("f5", for: .whole) == nil)
        for (s, does) in [
            ("control+h", "削除"), ("control+d", "文節を選択"), ("control+m", "確定"), ("control+[", "変換を取り消す"), ("f7", "カタカナ"),
            ("option+9", "「【」の入力"), ("option+space", "スペースの入力"), ("option+delete", "文節を削除"), ("control+delete", "再変換"),
            ("option+shift+r", "再変換"), ("control+'", "半角英字"),
        ] {
            #expect(b.conflict(Shortcut(text: s)!, for: .whole) == .fixed(does), "\(s)")
        }
        // 操作の一覧に無い動作は、同じ動作のキーで知らせる
        #expect(b.conflict("control+p", for: .whole) == .same("↑"))
        #expect(b.conflict("control+n", for: .whole) == .same("↓"))
        // 割り当てを外したキーは、競合とみなさない
        b[.back] = nil
        #expect(b.conflict("control+b", for: .whole) == nil)
        // ほかの操作のキーを割り当てると、元の操作は割り当てなしになる
        b[.whole] = "control+j"
        #expect(
            b[.whole] == "control+j" && b[.hiragana] == nil
                && b.saved == ["back": "", "whole": "control+j", "hiragana": ""])
        // 初期値に戻しても、割り当てを取られた操作はそのまま
        b[.whole] = "control+a"
        #expect(b.saved == ["back": "", "hiragana": ""])
        #expect(key(press("j"), b) == nil)
    }

    @Test func refusesWhatCannotWork() {
        func refusal(_ p: KeyPress) -> Shortcut.Refusal? {
            if case .failure(let r) = Shortcut.read(p) { r } else { nil }
        }
        #expect(refusal(press("a", command: true)) == .command)
        #expect(refusal(press("a", control: false)) == .needsModifier)
        #expect(refusal(press("a", control: false, shift: true)) == .needsModifier)
        #expect(refusal(KeyPress(code: 104, control: true)) == .unknown)
        #expect(refusal(KeyPress(code: 96)) == nil)
        #expect(refusal(KeyPress(code: 96, command: true)) == .command)
        #expect(Shortcut(text: "a") == nil)
        #expect(Shortcut(text: "shift+a") == nil)
        #expect(Shortcut(text: "control+") == nil)
        #expect(Shortcut(text: "control+ab") == nil)
        #expect(Shortcut(text: "control+あ") == nil)
        #expect(Shortcut(text: "control+A") == nil)
        #expect(
            ["option+z", "control+option+f12"].map { Shortcut(text: $0)!.mayNotArrive } == [true, true]
                && Shortcut(text: "control+z")!.mayNotArrive == false)
        // JIS キーボードの ¥ は US の \ と同じ
        #expect(try! Shortcut.read(press("¥")).get().text == "control+\\")
    }
}
