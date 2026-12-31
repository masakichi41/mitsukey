import MitsukeyLink
import SwiftUI

enum Pane: String, CaseIterable, Identifiable {
    /// 旧バージョンの設定値を引き継ぐため、保存名は app のままにする
    case general = "app"
    case dictionary, input, keys, engine
    var id: Self { self }

    var title: String {
        switch self {
        case .general: "一般"
        case .dictionary: "辞書"
        case .input: "入力"
        case .keys: "キー"
        case .engine: "変換"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .dictionary: "character.book.closed.ja"
        case .input: "text.cursor"
        case .keys: "keyboard"
        case .engine: "bolt"
        }
    }
}

/// ウィンドウの上端とタブは固定し、中身の高さに合わせて下端だけを伸縮する
struct SettingsView: View {
    @Environment(SettingsModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var isCalm
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("pane") private var last = Pane.dictionary
    @AppStorage(EngineKind.key, store: Host.store) private var engine = EngineKind.nano.rawValue
    @AppStorage(UpdateStatus.key, store: Host.store) private var update: UpdateStatus?
    @State private var picked: Pane?
    @State private var fit = WindowFit()

    var body: some View {
        panes
            .frame(width: 600)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self) {
                $0.size
            } action: {
                fit.resize(to: $0, isCalm: isCalm)
            }
            .frame(minHeight: 120, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(.container, edges: .top)
            .background { WindowReader { fit.window = $0 } }
            .onAppear {
                guard picked == nil else { return }
                picked = !model.isAdded ? .general : judge(Date()) == .fine ? last : .engine
            }
            .alert(
                "操作を完了できませんでした",
                isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })
            ) {
                Button("OK") {}
            } message: {
                Text(model.failure ?? "")
            }
    }

    private var panes: some View {
        // 遅延や停止の表示は時間の経過で消えるため、定期的に判定し直す
        TimelineView(.periodic(from: .now, by: 30)) { t in
            let health = judge(t.date)
            let pane = picked ?? last
            VStack(spacing: 0) {
                HStack(spacing: 4) { ForEach(Pane.allCases) { tab($0, isPicked: $0 == pane, news: news($0, health)) } }
                    .padding(.vertical, 8).frame(maxWidth: .infinity)
                    .accessibilityElement(children: .contain).accessibilityLabel("タブ")
                Divider()
                PaneContent(pane: pane, health: health).id(pane).transition(.opacity)
            }
        }
    }

    private func judge(_ now: Date) -> Health {
        Health.judge(
            model.events, engine: EngineKind.hasMedium ? EngineKind(rawValue: engine) ?? .nano : .nano, now: now)
    }

    /// アップデートは、ユーザーの操作が必要な場合だけ通知する
    private func news(_ p: Pane, _ health: Health) -> Color? {
        switch p {
        case .engine where health != .fine: .orange
        case .general where !model.isAdded: .orange
        case .general where Host.canUpdate && update?.seen(from: Host.version).state == .available:
            .blue
        default: nil
        }
    }

    private func tab(_ p: Pane, isPicked: Bool, news: Color?) -> some View {
        Button {
            withAnimation(isCalm ? nil : .easeOut(duration: 0.12)) { picked = p }
            last = p
        } label: {
            VStack(spacing: 3) {
                Image(systemName: p.symbol).font(.system(size: 18)).foregroundStyle(
                    isPicked ? Color.picked(contrast) : .secondary
                )
                .frame(height: 26)
                .overlay(alignment: .topTrailing) {
                    if let news { Circle().fill(news).frame(width: 8, height: 8).offset(x: 6, y: -2) }
                }
                // 文字が小さく、アクセントカラーではコントラストが不足する
                Text(p.title).font(.system(size: 11)).foregroundStyle(isPicked ? Color.primary : .secondary)
            }
            .frame(width: 68, height: 50)
            .background(isPicked ? Color.primary.opacity(0.07) : Color.clear, in: .rect(cornerRadius: 9))
            .overlay {
                if isPicked, contrast == .increased { RoundedRectangle(cornerRadius: 9).strokeBorder(.primary) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(news != nil ? "\(p.title) 通知あり" : p.title).accessibilityAddTraits(
            isPicked ? .isSelected : [])
    }
}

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
