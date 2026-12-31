import MitsukeyCore
import MitsukeyLink
import SwiftUI

@Observable final class KeyEditor {
    private(set) var bindings = KeyBindings(Host.store)
    private(set) var recording: KeyAction?
    private(set) var notice: String?
    /// 重複しているため、割り当ての確認を待っているキー
    private(set) var pending: Shortcut?
    /// 重複先が Mitsukey の操作で、割り当てると元の操作が使えなくなる
    private(set) var isReplacing = false
    var isInitial: Bool { bindings == KeyBindings() }
    private let recorder = KeyRecorder()

    func start(_ a: KeyAction) {
        guard recording != a else { return stop() }
        recording = a
        notice = nil
        pending = nil
        recorder.start { [weak self] in self?.received($0, for: a) }
    }

    func stop() {
        recorder.stop()
        recording = nil
        notice = nil
        pending = nil
    }
    func accept() { if let pending { set(pending) } }
    func reset() {
        stop()
        bindings = KeyBindings()
        bindings.save(to: Host.store)
    }

    func set(_ s: Shortcut?) {
        guard let a = recording else { return }
        stop()
        bindings[a] = s
        bindings.save(to: Host.store)
        if s?.mayNotArrive == true { say("⌥を含むキーはGhosttyなど一部のアプリで使用できません") }
    }

    private func received(_ outcome: KeyRecorder.Outcome, for a: KeyAction) {
        let old = pending
        pending = nil
        switch outcome {
        case .pressed(let s):
            switch bindings.conflict(s, for: a) {
            case nil: set(s)
            case .action(let other):
                pending = s
                isReplacing = true
                say("\(s.label)は“\(other.title)”で使用中")
            case .fixed(let does):
                pending = s
                isReplacing = true
                say("\(s.label)は“\(does)”で使用中")
            case .same(let key):
                pending = s
                isReplacing = true
                say("\(s.label)は\(key)と同じ動作")
            }
        case .taken(let s):
            pending = s
            isReplacing = false
            say("\(s.label)はmacOSでも使用中")
        case .missing: say("このキーはmacOSで使用中")
        case .confirmed: if let old { set(old) } else { fallthrough }
        case .refused: say("⌃か⌥を含むキーまたはFキーを入力")
        case .cleared: set(nil)
        case .cancelled: stop()
        }
    }

    private func say(_ text: String) {
        notice = text
        AccessibilityNotification.Announcement(text).post()
    }
}

struct KeysPane: View {
    @State private var editor = KeyEditor()
    @State private var focus: KeyAction?
    @State private var fixed: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            KeyboardPicture(bindings: editor.bindings, focus: focus, fixed: fixed, recording: editor.recording)
            HStack(alignment: .top, spacing: 56) {
                list([
                    (
                        "変換",
                        [
                            .fixed("次の候補", "space", ["space"]), .fixed("文節の区切りを変更", "⇧←  ⇧→", ["←", "→", "⇧"]),
                            .action(.whole), .fixed("変換を取り消す", "esc", ["esc"]),
                        ]
                    ),
                    (
                        "確定",
                        [.fixed("確定", "return", ["return"])] + commits + [.action(.reconvert)]
                    ),
                ])
                list([
                    (
                        "編集",
                        [
                            .fixed("文節を選択", "←  →", ["←", "→"]), .action(.back), .action(.forward),
                            .action(.deleteClause),
                        ]
                    ),
                    ("文字種", [.action(.hiragana), .action(.katakana), .action(.wideRoman), .action(.roman)]),
                ])
            }
            .padding(.top, 16)
            footer.frame(height: 24).padding(.top, 14)
        }
        .padding(.horizontal, 26).padding(.top, 20).padding(.bottom, 16)
        .onDisappear { editor.stop() }
    }

    /// US 配列には英数キーとかなキーがないため、入力ソースの切り替えと再変換のキーを案内する
    private var commits: [Item] {
        let away = SwitchKeys.current.away.map { Item.fixed("確定して英字入力", $0.joined(), $0.map { $0 == "🌐" ? "fn" : $0 }) }
        return [
            away, KeyLayout.detected == .jis ? .fixed("確定を取り消す", "かな 2回", ["かな"]) : .same("確定を取り消す", .reconvert),
        ].compactMap(\.self)
    }

    private enum Item {
        case action(KeyAction)
        /// 変更できる操作と、同じキーで行う操作
        case same(String, KeyAction)
        case fixed(String, String, [String])
    }

    private func list(_ groups: [(title: String, items: [Item])]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.offset) { i, g in
                Text(g.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).frame(
                    height: 24, alignment: .bottomLeading
                )
                .padding(.top, i == 0 ? 0 : 10).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                ForEach(Array(g.items.enumerated()), id: \.offset) { _, item in
                    Rectangle().fill(Rim(opacity: 0.07)).frame(height: 1)
                    switch item {
                    case .action(let a): row(a)
                    case .same(let name, let a):
                        fixedRow(name, editor.bindings[a]?.label ?? "なし").onHover { focus = $0 ? a : nil }
                    case .fixed(let name, let keys, let on): fixedRow(name, keys).onHover { fixed = $0 ? on : [] }
                    }
                }
            }
        }
    }

    /// 割り当てを変更できない行
    private func fixedRow(_ name: String, _ keys: String) -> some View {
        HStack {
            Text(name)
            Spacer(minLength: 8)
            Text(keys).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 8)
        }
        .frame(height: 24).contentShape(.rect)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name) \(keys)")
    }

    private func row(_ a: KeyAction) -> some View {
        let isRecording = editor.recording == a
        let shown = editor.bindings[a]?.label ?? "なし"
        return HStack {
            Text(a.title)
            Spacer(minLength: 8)
            Button {
                editor.start(a)
            } label: {
                Text(isRecording ? editor.pending?.label ?? "キーを入力…" : shown).foregroundStyle(
                    isRecording ? Color.accentColor : Color.primary
                )
                .font(.system(size: 12, weight: .medium)).padding(.horizontal, 8).frame(minWidth: 46, minHeight: 22)
                .background(Color.primary.opacity(isRecording ? 0.03 : 0.07), in: .rect(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(
                        isRecording ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Rim(opacity: 0)),
                        lineWidth: isRecording ? 2 : 0.5)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                "\(a.title) \(isRecording ? editor.pending?.spoken ?? "キーを入力" : editor.bindings[a]?.spoken ?? "割り当てなし")"
            ).accessibilityHint("キーの割り当てを変更します")
        }
        .frame(height: 24).contentShape(.rect)
        .background {
            if focus == a {
                RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07)).padding(.horizontal, -6)
            }
        }
        .onHover { focus = $0 ? a : nil }
    }

    private var footer: some View {
        HStack {
            if let n = editor.notice { Text(n).lineLimit(1) }
            if editor.recording != nil {
                if editor.pending != nil {
                    Button(editor.isReplacing ? "置き換える" : "割り当てる") { editor.accept() }
                } else if editor.notice == nil {
                    Button("割り当てを解除") { editor.set(nil) }
                }
                Button("キャンセル") { editor.stop() }
            }
            Spacer()
            Button("デフォルトに戻す") { editor.reset() }.disabled(editor.isInitial)
        }
    }
}
