import AppKit
import MitsukeyCore
import MitsukeyLink

/// フォーカスを奪わず、表示したまま入力できるショートカット一覧
final class KeysPanel {
    private typealias Row = (keys: String, does: String)
    private var panel: NSPanel?

    private static func sections(_ bindings: KeyBindings, editsInPlace: Bool) -> [(title: String, rows: [Row])] {
        // 一部が未割り当ての場合は1行にまとめず、割り当て済みの操作だけを載せる
        func row(_ actions: [KeyAction], _ does: String) -> [Row] {
            let keys = actions.compactMap { bindings[$0]?.label }
            return keys.count == actions.count
                ? [(keys.joined(separator: "　"), does)]
                : actions.count > 1 ? actions.flatMap { row([$0], $0.title) } : []
        }
        let away = SwitchKeys.current.away?.joined().replacingOccurrences(of: "space", with: "スペース")
        return [
            (
                "変換",
                [
                    ("スペース", "変換・次の候補"),
                    ("⇧← ⇧→", "文節の区切りを変更"),
                ] + row([.whole], "文全体を変換") + [
                    ("esc", "変換を取り消す")
                ]
            ),
            (
                "確定",
                // ?? より + が優先されるため、括弧で区切る
                (away.map { [($0, "確定して英字入力に切り替え")] } ?? [])
                    + [("return", "確定")]
                    // US 配列にはかなキーがないため、同じ動作をする再変換のキーを載せる
                    + (KeyLayout.detected == .jis
                        ? [("かな 2回", "確定を取り消す")] : row([.reconvert], "確定を取り消す"))
            ),
            (
                "編集",
                editsInPlace
                    ? [
                        ("← →", "文節を選択")
                    ] + row([.back, .forward], "1文字ずつ移動") + row([.deleteClause], "文節を削除") + [
                        ("return", "編集を終了"), ("esc", "編集を取り消す"),
                    ] : [("← →", "文節を選択")]
            ),
            (
                "文字種",
                row([.hiragana, .katakana], "ひらがな・カタカナ") + row([.wideRoman, .roman], "全角英字・半角英字")
                    + row([.reconvert], "選択した文字を再変換")
            ),
        ]
    }

    static func content(_ bindings: KeyBindings, editsInPlace: Bool) -> NSView {
        func label(_ text: String, _ font: NSFont, _ color: NSColor = .labelColor) -> NSTextField {
            let l = NSTextField(labelWithString: text)
            l.font = font
            l.textColor = color
            return l
        }
        let grid = NSGridView()
        grid.rowSpacing = 6
        grid.columnSpacing = 18
        grid.rowAlignment = .firstBaseline
        for (i, s) in sections(bindings, editsInPlace: editsInPlace).enumerated() {
            let title = grid.addRow(with: [
                label(s.title, .systemFont(ofSize: 11, weight: .semibold), .secondaryLabelColor),
                NSGridCell.emptyContentView,
            ])
            title.mergeCells(in: NSRange(location: 0, length: 2))
            title.topPadding = i == 0 ? 0 : 12
            for r in s.rows {
                grid.addRow(with: [
                    label(r.keys, .systemFont(ofSize: 13, weight: .medium)), label(r.does, .systemFont(ofSize: 13)),
                ])
            }
        }
        let view = NSView()
        view.addSubview(grid)
        grid.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20),
            grid.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 22),
            grid.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -22),
        ])
        view.setFrameSize(view.fittingSize)
        return view
    }

    func show(_ bindings: KeyBindings, editsInPlace: Bool) {
        let content = Self.content(bindings, editsInPlace: editsInPlace)
        let p =
            panel
            ?? NSPanel(
                contentRect: content.frame, styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
                backing: .buffered, defer: true)
        if panel == nil {
            p.title = "キーボードショートカット"
            p.isReleasedWhenClosed = false
            p.isFloatingPanel = true
            p.becomesKeyOnlyIfNeeded = true
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel = p
        }
        // contentView に設定するとウィンドウの大きさに合わせて変わるため、先に取得する
        let size = content.frame.size
        let corner = NSPoint(x: p.frame.minX, y: p.frame.maxY)
        p.contentView = content
        p.setContentSize(size)
        // 入力位置と重なりにくい画面右上に表示し、表示中の場合は位置を変えない
        if p.isVisible {
            p.setFrameTopLeftPoint(corner)
        } else if let s = NSScreen.main?.visibleFrame {
            p.setFrameTopLeftPoint(NSPoint(x: s.maxX - p.frame.width - 16, y: s.maxY - 16))
        }
        p.orderFrontRegardless()
    }
}
