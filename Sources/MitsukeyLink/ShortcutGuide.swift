import MitsukeyCore

/// キーボードショートカットの一覧
/// 入力メニューのパネルは使えるキーを見せるだけで、設定アプリは割り当てを変更するため、
/// 載せる行と文言が異なる
public enum ShortcutGuide {
    private static let convert = "変換", commit = "確定", edit = "編集", script = "文字種"

    // MARK: 入力メニューのパネル

    public struct Row: Equatable, Sendable {
        public let keys, does: String
        init(_ keys: String, _ does: String) { (self.keys, self.does) = (keys, does) }
    }
    public struct Section: Equatable, Sendable {
        public let title: String
        public let rows: [Row]
    }

    public static func panel(_ bindings: KeyBindings, editsInPlace: Bool, switchKeys: SwitchKeys = .current)
        -> [Section]
    {
        // 一部が未割り当ての場合は1行にまとめず、割り当て済みの操作だけを載せる
        func row(_ actions: [KeyAction], _ does: String) -> [Row] {
            let keys = actions.compactMap { bindings[$0]?.label }
            return keys.count == actions.count
                ? [Row(keys.joined(separator: "　"), does)]
                : actions.count > 1 ? actions.flatMap { row([$0], $0.title) } : []
        }
        let away = switchKeys.away?.joined().replacingOccurrences(of: "space", with: "スペース")
        return [
            Section(
                title: convert,
                rows: [Row("スペース", "変換・次の候補"), Row("⇧← ⇧→", "文節の区切りを変更")] + row([.whole], "文全体を変換")
                    + [Row("esc", "変換を取り消す")]),
            Section(
                title: commit,
                rows: (away.map { [Row($0, "確定して英字入力に切り替え")] } ?? []) + [Row("return", "確定")]
                    // US 配列にはかなキーがないため、同じ動作をする再変換のキーを載せる
                    + (switchKeys.isJIS ? [Row("かな 2回", "確定を取り消す")] : row([.reconvert], "確定を取り消す"))),
            Section(
                title: edit,
                rows: editsInPlace
                    ? [Row("← →", "文節を選択")] + row([.back, .forward], "1文字ずつ移動") + row([.deleteClause], "文節を削除")
                        + [Row("return", "編集を終了"), Row("esc", "編集を取り消す")]
                    : [Row("← →", "文節を選択")]),
            Section(
                title: script,
                rows: row([.hiragana, .katakana], "ひらがな・カタカナ") + row([.wideRoman, .roman], "全角英字・半角英字")
                    + row([.reconvert], "選択した文字を再変換")),
        ]
    }

    // MARK: 設定アプリ

    public enum Item: Equatable, Sendable {
        /// 割り当てを変更できる操作
        case action(KeyAction)
        /// 変更できる操作と、同じキーで行う操作
        case same(String, KeyAction)
        /// 割り当てを変更できない操作で、値は名前、表示するキー、キーボードの図で強調するキー
        case fixed(String, String, [String])
    }
    public struct Group: Equatable, Sendable {
        public let title: String
        public let items: [Item]
    }

    public static func settings(switchKeys: SwitchKeys = .current) -> [Group] {
        // US 配列には英数キーとかなキーがないため、入力ソースの切り替えと再変換のキーを案内する
        let away = switchKeys.away.map { Item.fixed("確定して英字入力", $0.joined(), $0.map { $0 == "🌐" ? "fn" : $0 }) }
        let undo: Item = switchKeys.isJIS ? .fixed("確定を取り消す", "かな 2回", ["かな"]) : .same("確定を取り消す", .reconvert)
        return [
            Group(
                title: convert,
                items: [
                    .fixed("次の候補", "space", ["space"]), .fixed("文節の区切りを変更", "⇧←  ⇧→", ["←", "→", "⇧"]),
                    .action(.whole), .fixed("変換を取り消す", "esc", ["esc"]),
                ]),
            Group(
                title: commit,
                items: [.fixed("確定", "return", ["return"])] + [away, undo].compactMap(\.self) + [.action(.reconvert)]),
            Group(
                title: edit,
                items: [
                    .fixed("文節を選択", "←  →", ["←", "→"]), .action(.back), .action(.forward), .action(.deleteClause),
                ]),
            Group(
                title: script, items: [.action(.hiragana), .action(.katakana), .action(.wideRoman), .action(.roman)]),
        ]
    }
}
