import Foundation
import MitsukeyTestSupport
import Testing

@testable import MitsukeyCore
@testable import MitsukeyLink

/// ショートカットの割り当てを、設定に保存して読み込む
@Suite struct KeyBindingsSavingTests {
    private let temp = TempFolder()

    /// 壊れた値と重複した値は、割り当てなしにする
    @Test func survivesSaving() throws {
        let store = temp.defaults("a")
        var b = KeyBindings(store)
        #expect(b == KeyBindings())
        b[.whole] = "control+shift++"
        b[.roman] = nil
        b.save(to: store)
        #expect(KeyBindings(store) == b && b[.whole]!.label == "⌃⇧+")
        KeyBindings().save(to: store)
        #expect(store.object(forKey: KeyBindings.key) == nil)
        #expect(KeyBindings(store) == KeyBindings())
        let broken = KeyBindings(saved: ["whole": "command+a", "back": "control+f", "知らない": "control+z"])
        #expect(
            broken[.whole] == nil && broken[.back] == "control+f" && broken[.forward] == nil
                && broken[.roman] == "control+;")
        // すべての操作の初期値が、保存形式から復元できること
        for a in KeyAction.allCases {
            #expect(Shortcut(text: a.initial.text) == a.initial, "\(a)")
            #expect((try? Shortcut.read(a.initial.press).get()) == a.initial, "\(a)")
        }
    }
}
