import AppKit
import SwiftUI

final class WindowFit {
    weak var window: NSWindow? {
        didSet {
            guard let window else { return }
            window.styleMask.remove(.resizable)
            window.standardWindowButton(.zoomButton)?.isEnabled = false
            // 中身の高さは、ウィンドウの生成前に決まることがある
            if let size { resize(to: size, isCalm: true) }
        }
    }
    private var size: CGSize?, isShown = false

    func resize(to new: CGSize, isCalm: Bool) {
        size = new
        guard let window, new.height > 0 else { return }
        var f = window.frame
        let target = window.frameRect(forContentRect: NSRect(origin: .zero, size: new)).size
        defer { isShown = true }
        guard abs(target.height - f.height) > 0.5 || abs(target.width - f.width) > 0.5 else { return }
        f.origin.y -= target.height - f.height
        f.size = target
        if let screen = window.screen?.visibleFrame, f.minY < screen.minY {
            f.origin.y = min(screen.minY, screen.maxY - f.height)
        }
        guard isShown, !isCalm else { return window.setFrame(f, display: true) }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.2
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().setFrame(f, display: true)
        }
    }
}

struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void
    final class Reader: NSView {
        var found: (NSWindow) -> Void = { _ in }
        override func viewDidMoveToWindow() { if let window { found(window) } }
    }
    func makeNSView(context: Context) -> Reader {
        let v = Reader()
        v.found = found
        return v
    }
    func updateNSView(_ v: Reader, context: Context) {}
}
