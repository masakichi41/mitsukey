import AppKit
import MitsukeyCore

/// 選択中の文節を区別せず、未確定文字列を1本の下線で描画するアプリ（Ghostty など）向けの目印
final class ClauseMarker {
    private let panel = NSPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private static let thickness: CGFloat = 3
    private let clauseBackground = CALayer(), clauseUnderline = CALayer(), caretLine = CALayer()

    init() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = .besideText
        let view = NSView()
        view.wantsLayer = true
        for l in [clauseBackground, clauseUnderline, caretLine] { view.layer?.addSublayer(l) }
        clauseBackground.cornerRadius = 3
        clauseUnderline.cornerRadius = Self.thickness / 2
        caretLine.cornerRadius = 1
        panel.contentView = view
    }

    /// clause と caret は画面座標
    func show(_ clause: NSRect?, caret: NSRect?, level: Int) {
        let mark = caret.map { NSRect(x: $0.minX - 1, y: $0.minY, width: 2, height: $0.height) }
        guard let frame = [clause, mark].compactMap(\.self).reduce(nil, { (a: NSRect?, b) in a?.union(b) ?? b }) else {
            return hide()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            clauseUnderline.backgroundColor = NSColor.controlAccentColor.cgColor
            caretLine.backgroundColor = NSColor.controlAccentColor.cgColor
            clauseBackground.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
        }
        func place(_ layer: CALayer, _ r: NSRect?) {
            layer.isHidden = r == nil
            if let r { layer.frame = r.offsetBy(dx: -frame.minX, dy: -frame.minY) }
        }
        place(clauseBackground, clause)
        place(clauseUnderline, clause.map { NSRect(x: $0.minX, y: $0.minY, width: $0.width, height: Self.thickness) })
        place(caretLine, mark)
        CATransaction.commit()
        panel.level = NSWindow.Level(rawValue: level + 1)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }
}
