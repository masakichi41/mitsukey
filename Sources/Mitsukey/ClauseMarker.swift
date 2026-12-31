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

/// ターミナルの1桁の幅で、未確定文字列の先頭の位置しか返さないアプリで文節の位置の計算に使う
/// 先頭の文節の自動確定で先頭が右へ動いた距離から測り、アプリと行の高さごとに保存する
enum CellWidth {
    /// どの位置を問い合わせても先頭の位置を返すアプリ
    static var uniform: Set<String> = []

    private static func key(_ app: String, _ height: CGFloat) -> String { "cell.\(app).\(Int(height * 10))" }

    static func known(_ app: String, _ height: CGFloat) -> CGFloat? {
        let w = UserDefaults.standard.double(forKey: key(app, height))
        return w > 0 ? w : nil
    }

    /// 実測前の推定値で、等幅フォントでは行の高さの半分弱が多い
    static func usual(_ height: CGFloat) -> CGFloat { height * 0.46 }

    static func learn(_ app: String, from a: NSRect, to b: NSRect, cells: CGFloat) {
        guard a.minY == b.minY, a.height == b.height, cells >= 2 else { return }
        let w = (b.minX - a.minX) / cells
        guard (a.height * 0.3...a.height * 0.75).contains(w), abs((known(app, a.height) ?? 0) - w) > 0.05 else {
            return
        }
        UserDefaults.standard.set(w, forKey: key(app, a.height))
    }

    /// range は UTF-16 の位置
    /// start は1桁目の左端ではなく中央（Ghostty の仕様）
    static func rect(of range: Range<Int>, in text: String, start: NSRect, cell: CGFloat, app: String) -> NSRect {
        let left = start.minX - cell / 2
        // 画面分割時は、分割の境界ではなくウィンドウの右端までの桁数になる
        let room = right(of: app, at: NSPoint(x: start.minX, y: start.midY)).map {
            Int((($0 - left) / cell).rounded(.down))
        }
        let c = CellLayout(text, room: room).columns(range)
        return NSRect(
            x: left + CGFloat(c.lowerBound) * cell, y: start.minY, width: CGFloat(c.count) * cell, height: start.height)
    }

    /// ウィンドウのタイトルや内容は参照しない
    private static func right(of app: String, at p: NSPoint) -> CGFloat? {
        guard let top = NSScreen.screens.first?.frame.maxY,
            let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return nil }
        let point = CGPoint(x: p.x, y: top - p.y)
        for w in all where w[kCGWindowLayer as String] as? Int == 0 {
            guard let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b),
                r.contains(point), let pid = w[kCGWindowOwnerPID as String] as? pid_t
            else { continue }
            if NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == app { return r.maxX }
        }
        return nil
    }
}
