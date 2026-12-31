import AppKit

extension NSWindow.CollectionBehavior {
    /// .stationary を付けると、動画のフルスクリーン解除後にウィンドウが出なくなる（macOS 27.3）
    static let besideText: Self = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
}
