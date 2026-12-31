import Foundation
import MitsukeyCore

/// 入力ソースの切り替えキー（システム設定で変更できるため、現在の設定から読む）
public struct SwitchKeys {
    let isJIS: Bool
    /// com.apple.symbolichotkeys の AppleSymbolicHotKeys（変更していない項目は含まれない）
    let hotKeys: [String: Any]?
    /// com.apple.HIToolbox の AppleFnUsageType（1 は 🌐 キーで入力ソースを切り替え）
    let fn: Int?

    public init(isJIS: Bool, hotKeys: [String: Any]?, fn: Int?) {
        self.isJIS = isJIS
        self.hotKeys = hotKeys
        self.fn = fn
    }

    public static var current: SwitchKeys {
        SwitchKeys(
            isJIS: KeyLayout.detected == .jis,
            hotKeys: UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys"),
            fn: UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int)
    }

    /// others は、ほかに切り替えられる入力ソースの数
    /// 2つ以上ある場合、「前の入力ソースを選択」では追加直後の入力ソースに切り替わらない
    public func hint(others: Int) -> String {
        if isJIS { return "かなキーで切り替え" }
        if others < 2, let previous {
            return previous.joined().replacingOccurrences(of: "space", with: "スペース") + "で切り替え"
        }
        return fn == 1 ? "🌐キーで切り替え" : "メニューバーの入力メニューで切り替え"
    }

    /// ほかの入力ソースに切り替えるキー（変換中の文は確定される）
    public var away: [String]? { isJIS ? ["英数"] : previous ?? (fn == 1 ? ["🌐"] : nil) }

    /// 「前の入力ソースを選択」のキー（無効の場合は nil）
    private var previous: [String]? {
        guard let item = hotKeys?["60"] as? [String: Any] else { return ["⌃", "space"] }
        guard item["enabled"] as? Bool == true, let value = item["value"] as? [String: Any],
            let p = value["parameters"] as? [Int], p.count == 3, p[1] == Int(KeyCode.space) || (33..<127).contains(p[0])
        else { return nil }
        let held = [(0x40000, "⌃"), (0x80000, "⌥"), (0x20000, "⇧"), (0x100000, "⌘")].filter { p[2] & $0.0 != 0 }.map(
            \.1)
        return held + [p[1] == Int(KeyCode.space) ? "space" : String(UnicodeScalar(UInt8(p[0]))).uppercased()]
    }
}
