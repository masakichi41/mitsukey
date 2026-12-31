import AppKit
import MitsukeyCore
import MitsukeyLink

/// フォーカスを奪わず、表示したまま入力できるショートカット一覧
final class KeysPanel {
    private var panel: NSPanel?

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
        for (i, s) in ShortcutGuide.panel(bindings, editsInPlace: editsInPlace).enumerated() {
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
