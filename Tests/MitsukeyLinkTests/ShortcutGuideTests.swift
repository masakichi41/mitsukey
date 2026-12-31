import Testing

@testable import MitsukeyCore
@testable import MitsukeyLink

@Suite struct ShortcutGuideTests {
    private let jis = SwitchKeys(isJIS: true, hotKeys: nil, fn: nil)
    /// 「前の入力ソースを選択」を変更していない US 配列
    private let us = SwitchKeys(isJIS: false, hotKeys: nil, fn: nil)
    /// 切り替えキーを無効にし、🌐 キーも使わない US 配列
    private let none = SwitchKeys(isJIS: false, hotKeys: ["60": ["enabled": false]], fn: nil)

    private func rows(
        _ title: String, _ keys: SwitchKeys, _ bindings: KeyBindings = KeyBindings(), inPlace: Bool = true
    )
        -> [[String]]
    {
        ShortcutGuide.panel(bindings, editsInPlace: inPlace, switchKeys: keys).first { $0.title == title }?.rows.map {
            [$0.keys, $0.does]
        } ?? []
    }

    @Test func panelAlwaysShowsReturn() throws {
        #expect(rows("確定", jis) == [["英数", "確定して英字入力に切り替え"], ["return", "確定"], ["かな 2回", "確定を取り消す"]])
        let reconvert = try #require(KeyBindings()[.reconvert]?.label)
        #expect(rows("確定", us) == [["⌃スペース", "確定して英字入力に切り替え"], ["return", "確定"], [reconvert, "確定を取り消す"]])
        #expect(rows("確定", none) == [["return", "確定"], [reconvert, "確定を取り消す"]])
    }

    @Test func panelListsOnlyAssignedKeys() throws {
        var bindings = KeyBindings()
        let back = try #require(bindings[.back]?.label)
        let forward = try #require(bindings[.forward]?.label)
        let delete = try #require(bindings[.deleteClause]?.label)
        #expect(
            rows("編集", jis) == [
                ["← →", "文節を選択"], [back + "　" + forward, "1文字ずつ移動"], [delete, "文節を削除"], ["return", "編集を終了"],
                ["esc", "編集を取り消す"],
            ])
        // 片方だけの場合は、まとめた名前ではなく操作の名前で載せる
        bindings[.forward] = nil
        bindings[.deleteClause] = nil
        #expect(
            rows("編集", jis, bindings) == [
                ["← →", "文節を選択"], [back, KeyAction.back.title], ["return", "編集を終了"], ["esc", "編集を取り消す"],
            ])
        bindings[.reconvert] = nil
        #expect(rows("確定", us, bindings) == [["⌃スペース", "確定して英字入力に切り替え"], ["return", "確定"]])
        #expect(rows("編集", jis, inPlace: false) == [["← →", "文節を選択"]])
    }

    @Test func panelKeepsTheOrderOfSections() {
        #expect(
            ShortcutGuide.panel(KeyBindings(), editsInPlace: true, switchKeys: jis).map(\.title) == [
                "変換", "確定", "編集", "文字種",
            ])
        #expect(ShortcutGuide.settings(switchKeys: jis).map(\.title) == ["変換", "確定", "編集", "文字種"])
    }

    @Test func settingsOffersEveryAction() {
        for keys in [jis, us, none] {
            let actions = ShortcutGuide.settings(switchKeys: keys).flatMap(\.items).compactMap {
                if case .action(let a) = $0 { a } else { nil }
            }
            #expect(Set(actions) == Set(KeyAction.allCases))
            #expect(actions.count == KeyAction.allCases.count)
        }
    }

    @Test func settingsExplainsHowToLeaveAndUndo() {
        func commit(_ keys: SwitchKeys) -> [ShortcutGuide.Item] {
            ShortcutGuide.settings(switchKeys: keys).first { $0.title == "確定" }?.items ?? []
        }
        #expect(
            commit(jis) == [
                .fixed("確定", "return", ["return"]), .fixed("確定して英字入力", "英数", ["英数"]),
                .fixed("確定を取り消す", "かな 2回", ["かな"]), .action(.reconvert),
            ])
        #expect(
            commit(us) == [
                .fixed("確定", "return", ["return"]), .fixed("確定して英字入力", "⌃space", ["⌃", "space"]),
                .same("確定を取り消す", .reconvert), .action(.reconvert),
            ])
        // 🌐 キーは、キーボードの図では fn として強調する
        let globe = SwitchKeys(isJIS: false, hotKeys: ["60": ["enabled": false]], fn: 1)
        #expect(commit(globe)[1] == .fixed("確定して英字入力", "🌐", ["fn"]))
        #expect(
            commit(none) == [.fixed("確定", "return", ["return"]), .same("確定を取り消す", .reconvert), .action(.reconvert)])
    }
}
