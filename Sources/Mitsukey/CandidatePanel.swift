import AppKit
import MitsukeyCore

/// 寸法、余白、色は Apple 日本語入力（macOS 27.3、文字サイズ16）に合わせる
final class CandidatePanel {
    enum Metric {
        static let row: CGFloat = 28, radius: CGFloat = 14, fullWidth: CGFloat = 294
        static let gapRatio: CGFloat = 0.3
        static let compactInset: CGFloat = 8, fullInset: CGFloat = 16
        static let screenMargin: CGFloat = 6

        /// Apple 日本語入力は非表示の候補も幅に含めるため、よくある長さで近い幅になる値にしている
        static func width(_ popup: Popup, widest: CGFloat) -> CGFloat {
            if popup.isFull { return max(fullWidth, widest + 142) }
            let isShort = popup.rows.allSatisfy { $0.words.reading.count <= 2 && $0.text.count <= 2 }
            return isShort ? 89 : max(134, widest + (widest > 150 ? 46 : 76))
        }
    }

    private let panel = FreePanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let glass = NSGlassEffectView()
    private let scroll = NSScrollView()
    private let list = CandidateListView()
    private let notes = NotesPopover()

    init() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // 外枠もウィンドウの影として描画される
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = .besideText
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        glass.cornerRadius = Metric.radius
        glass.contentView = scroll
        panel.contentView = glass
    }

    /// 初回表示の遅延を防ぐため、透明な状態で一度表示しておく
    func prepare() {
        panel.alphaValue = 0
        show(Popup(rows: [Choice("候補", "こうほ")], selected: 0, offset: 0), line: .zero, level: 0) { _ in }
        hide()
        panel.alphaValue = 1
    }

    /// line は画面座標
    func show(_ popup: Popup, line: NSRect, level: Int, choose: @escaping (Int) -> Void) {
        let widest = popup.rows.map { list.width(of: $0.label) }.max() ?? 0
        let screen =
            (NSScreen.screens.first { $0.frame.contains(NSPoint(x: line.midX, y: line.midY)) } ?? NSScreen.main)?
            .visibleFrame ?? .zero
        let limit = screen.isEmpty ? .greatestFiniteMagnitude : screen.width - Metric.screenMargin * 2
        let size = NSSize(
            width: ceil(min(Metric.width(popup, widest: widest), limit)), height: Metric.row * CGFloat(popup.drawnRows))
        list.update(popup, choose: choose)
        list.setFrameSize(
            NSSize(width: size.width, height: Metric.row * CGFloat(max(popup.rows.count, popup.top + popup.drawnRows))))

        let inset = popup.isFull ? Metric.fullInset : Metric.compactInset
        let gap = (line.height * Metric.gapRatio).rounded()
        var origin = NSPoint(x: line.minX - inset, y: min(line.minY - gap, screen.maxY) - size.height)
        if origin.y < screen.minY { origin.y = line.maxY + gap }
        origin.x = max(screen.minX + Metric.screenMargin, min(origin.x, screen.maxX - Metric.screenMargin - size.width))
        panel.level = NSWindow.Level(rawValue: level + 1)
        let isResized = panel.frame.size != size
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
        glass.layoutSubtreeIfNeeded()

        scroll.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(popup.top) * Metric.row))
        scroll.reflectScrolledClipView(scroll.contentView)
        panel.orderFrontRegardless()
        if isResized { panel.invalidateShadow() }

        guard let i = popup.selected, Settings.isOn(.showsNotes) else { return notes.hide() }
        notes.follow(popup.rows[i], height: max(size.height, Metric.row * 5) - 20) { [weak self] found in
            guard let self, self.panel.isVisible else { return nil }
            self.list.setBook(found, for: i)
            return (self.list, self.list.rect(of: i))
        }
    }

    func hide() {
        notes.hide()
        panel.orderOut(nil)
    }
}

/// 標準のウィンドウはメニューバーを避けて下にずれるため、位置の補正を無効にする
private final class FreePanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class CandidateListView: NSView {
    private var popup = Popup(rows: [], selected: nil, offset: 0)
    private var hasBook = false
    private var choose: (Int) -> Void = { _ in }
    private let font = NSFont.systemFont(ofSize: 16), numberFont = NSFont.systemFont(ofSize: 9),
        nameFont = NSFont.systemFont(ofSize: 12)

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func width(of s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }
    func rect(of i: Int) -> NSRect {
        NSRect(x: 0, y: CGFloat(i) * CandidatePanel.Metric.row, width: bounds.width, height: CandidatePanel.Metric.row)
    }

    func update(_ popup: Popup, choose: @escaping (Int) -> Void) {
        if popup.selected != self.popup.selected || popup.rows != self.popup.rows { hasBook = false }
        self.popup = popup
        self.choose = choose
        needsDisplay = true
    }

    func setBook(_ on: Bool, for i: Int) {
        guard popup.selected == i, hasBook != on else { return }
        hasBook = on
        setNeedsDisplay(rect(of: i))
    }

    override func draw(_ dirty: NSRect) {
        for i in popup.rows.indices {
            let row = rect(of: i)
            guard row.intersects(dirty) else { continue }
            let isSelected = i == popup.selected
            if isSelected {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: row.insetBy(dx: 2, dy: 2), xRadius: 12, yRadius: 12).fill()
            } else if i + 1 != popup.selected {
                NSColor.quinaryLabelColor.setFill()
                NSRect(x: 8, y: row.maxY - 1, width: row.width - 16, height: 1).fill()
            }
            let ink: NSColor = isSelected ? .white : .labelColor
            if popup.isFull, (popup.top..<(popup.top + 9)).contains(i) {
                draw("\(i - popup.top + 1)", numberFont, isSelected ? .white : .secondaryLabelColor, x: 5.5, in: row)
            }
            let x = popup.isFull ? CandidatePanel.Metric.fullInset : CandidatePanel.Metric.compactInset
            draw(popup.rows[i].label, font, ink, x: x, in: row)
            if popup.isFull, let name = popup.rows[i].scriptName {
                let end = width(of: popup.rows[i].text) + 16
                let column = stride(from: CGFloat(56), through: 1000, by: 44).first { $0 >= end } ?? end
                draw(name, nameFont, isSelected ? .white : .tertiaryLabelColor, x: x + column, in: row)
            }
            let symbol = popup.rows[i].mark == .corrected ? "info.circle" : isSelected && hasBook ? "book" : nil
            if let symbol,
                let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(
                        .init(pointSize: 11, weight: .regular).applying(.init(paletteColors: [ink])))
            {
                image.draw(
                    in: NSRect(
                        x: row.maxX - 9 - image.size.width, y: row.midY - image.size.height / 2,
                        width: image.size.width, height: image.size.height))
            }
        }
    }

    private func draw(_ s: String, _ font: NSFont, _ color: NSColor, x: CGFloat, in row: NSRect) {
        let t = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
        t.draw(at: NSPoint(x: x, y: row.midY - t.size().height / 2 - 0.5))
    }

    override func mouseDown(with event: NSEvent) {
        let i = Int(convert(event.locationInWindow, from: nil).y / CandidatePanel.Metric.row)
        if popup.rows.indices.contains(i) { choose(i) }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityValue() -> Any? { popup.selected.map { popup.rows[$0].text } }
}
