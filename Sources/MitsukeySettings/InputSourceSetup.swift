import Carbon
import MitsukeyLink

/// 入力ソースへの追加と、切り替え方の案内
extension IME {
    static var isEnabled: Bool { sources.contains(where: \.isSelectable) }
    static var sources: [TISInputSource] { InputSources.list([kTISPropertyBundleID: id]) }

    /// 初回はシステムがユーザーに許可を求めるため、完了まで最大1分ほど待つ
    static func enable() async -> Bool {
        let p = Process()
        p.executableURL = Bundle(url: url)?.executableURL
        p.arguments = ["--register"]
        p.standardOutput = FileHandle.nullDevice
        return await withCheckedContinuation { c in
            p.terminationHandler = { c.resume(returning: $0.terminationStatus == 0) }
            do { try p.run() } catch {
                p.terminationHandler = nil
                c.resume(returning: false)
            }
        }
    }

    /// かなキーは最後に使った日本語入力に切り替わるため、一度選択してから元の入力ソースに戻す
    static func touch() {
        guard let now = InputSources.current, let mine = sources.first(where: \.isSelectable), now != mine,
            TISSelectInputSource(mine) == noErr
        else { return }
        TISSelectInputSource(now)
    }

    private static var others: Int {
        let all = InputSources.list([
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource as Any,
            kTISPropertyInputSourceIsSelectCapable: true,
        ])
        return max(0, all.count - sources.filter(\.isSelectable).count)
    }

    static var switchHint: String { SwitchKeys.current.hint(others: others) }
}
