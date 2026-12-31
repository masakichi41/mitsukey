import AppKit
import MitsukeyCore

/// 選択中の候補の意味を表示する吹き出し
final class NotesPopover {
    private static let delay = 0.55
    /// 吹き出しの矢印と縁に必要な外側の幅
    private static let margin: CGFloat = 13
    private let popover = NSPopover()
    private let text = NotesText(frame: NSRect(x: 0, y: 0, width: 390, height: 120))
    private var turn = 0

    init() {
        popover.behavior = .applicationDefined
        popover.animates = false
        text.drawsBackground = false
        text.isEditable = false
        text.isSelectable = false
        text.textContainerInset = NSSize(width: 21, height: 15)
        text.isVerticallyResizable = true
        // 行の高さは DictionaryText で決めるため、フォントの行間を加えない
        text.textLayoutManager?.usesFontLeading = false
        text.maxSize = NSSize(width: 390, height: CGFloat.greatestFiniteMagnitude)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        // 自動の余白が付くと、スクロール不要な短い文だけが下にずれる
        scroll.automaticallyAdjustsContentInsets = false
        // 背景色を矢印の部分まで塗る
        let back = NotesBackground(
            frame: NSRect(x: 0, y: 0, width: 390 + Self.margin * 2, height: 120 + Self.margin * 2))
        back.addSubview(scroll)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let safe = back.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
        ])
        popover.hasFullSizeContent = true
        let controller = NSViewController()
        controller.view = back
        popover.contentViewController = controller
    }

    func hide() {
        turn += 1
        if popover.isShown { popover.close() }
    }

    /// anchor は辞書の項目の有無を受け取り、吹き出しの表示位置を返す
    func follow(_ choice: Choice, height: CGFloat, anchor: @escaping (Bool) -> (NSView, NSRect)?) {
        hide()
        let mine = turn
        // 複数の文節にわたる候補では先頭の語の意味しか出せないため、表示しない
        guard choice.mark == .none, ClauseSplitter.split(choice.words).count == 1,
            let word = choice.words.first(where: { w in w.surface != w.reading && w.reading.count > 0 })
        else { return }
        SystemDictionary.queue.async {
            let entries = SystemDictionary.entries(word)
            DispatchQueue.main.async {
                guard self.turn == mine, anchor(!entries.isEmpty) != nil, !entries.isEmpty else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay) {
                    guard self.turn == mine, let (view, rect) = anchor(true) else { return }
                    self.text.textStorage?.setAttributedString(DictionaryText.make(entries))
                    self.text.scroll(.zero)
                    let size = NSSize(width: 390 + Self.margin * 2, height: height + Self.margin * 2)
                    // 初回表示では view のサイズが優先されるため、contentSize と揃える
                    self.popover.contentViewController?.view.setFrameSize(size)
                    self.popover.contentSize = size
                    self.popover.show(relativeTo: rect, of: view, preferredEdge: .maxX)
                    self.center(on: view.window)
                }
            }
        }
    }

    /// Apple 日本語入力と同じく、本体は候補ウィンドウの中央に置き、矢印だけを選択行に向ける
    /// 画面の端で本体をずらすための NSPopover の非公開メソッドを使う
    private func center(on panel: NSWindow?) {
        let update = Selector(("_updateAnchorPoint"))
        guard PrivateCalls.isAllowed, let panel, let screen = panel.screen?.visibleFrame,
            let window = popover.contentViewController?.view.window, popover.responds(to: update)
        else { return }
        let height = window.frame.height
        let y = min(max(panel.frame.midY - height / 2, screen.minY), screen.maxY - height)
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: y))
        popover.perform(update)
    }
}

/// vibrancy が有効だと、番号などの灰色の文字が読めないほど薄くなる
private final class NotesText: NSTextView {
    override var allowsVibrancy: Bool { false }
}

/// ダークモードで白いページに重なっても読めるよう、Apple 日本語入力の吹き出しに近い色を敷く
private final class NotesBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua else { return }
        NSColor(white: 0.326, alpha: 0.306).setFill()
        bounds.fill()
    }
}
