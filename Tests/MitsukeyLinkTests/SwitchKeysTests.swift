import MitsukeyLink
import Testing

@Suite struct SwitchKeysTests {
    private func us(_ enabled: Bool, _ parameters: [Int], fn: Int? = nil) -> SwitchKeys {
        let key: [String: Any] = ["enabled": enabled, "value": ["type": "standard", "parameters": parameters]]
        return SwitchKeys(isJIS: false, hotKeys: ["60": key], fn: fn)
    }
    private let jis = SwitchKeys(isJIS: true, hotKeys: nil, fn: nil)

    /// US 配列では、「前の入力ソースを選択」に割り当てたキーを表示する
    @Test func followsTheShortcut() {
        let untouched = SwitchKeys(isJIS: false, hotKeys: nil, fn: nil)
        #expect(untouched.hint(others: 1) == "⌃スペースで切り替え")
        #expect(untouched.away == ["⌃", "space"])
        #expect(us(true, [32, 49, 0x60000]).hint(others: 1) == "⌃⇧スペースで切り替え")
        #expect(us(true, [32, 49, 0x60000]).away == ["⌃", "⇧", "space"])
        #expect(us(true, [106, 38, 0x100000]).hint(others: 1) == "⌘Jで切り替え")
    }

    /// ショートカットがオフの場合
    @Test func fallsBack() {
        let off = [32, 49, 0x40000]
        #expect(us(false, off, fn: 1).hint(others: 1) == "🌐キーで切り替え")
        #expect(us(false, off, fn: 1).away == ["🌐"])
        #expect(us(false, off, fn: 2).hint(others: 1) == "メニューバーの入力メニューで切り替え")
        #expect(us(false, off, fn: 2).away == nil)
        #expect(us(true, [65535, 122, 0]).away == nil)
        #expect(jis.hint(others: 3) == "かなキーで切り替え")
        #expect(jis.away == ["英数"])
    }

    /// Apple の日本語入力も有効だと、「前の入力ソースを選択」ではそちらに切り替わる
    @Test func tellsTheMenuWhenAnotherSourceIsPrevious() {
        #expect(us(true, [32, 49, 0x40000]).hint(others: 2) == "メニューバーの入力メニューで切り替え")
        #expect(us(true, [32, 49, 0x40000], fn: 1).hint(others: 2) == "🌐キーで切り替え")
    }
}
