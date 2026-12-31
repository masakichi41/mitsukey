import MitsukeyCore
import MitsukeyLink
import SwiftUI

extension KeyLayout {
    /// 段ごとのキーの名前と幅（⇧r などの r は右側のキー）
    fileprivate var rows: [[(String, CGFloat)]] {
        let letters = { (s: String) in s.map { (String($0), CGFloat(1)) } }
        return switch self {
        case .us:
            [
                letters("`1234567890-=") + [("delete", 1.5)],
                [("tab", 1.5)] + letters("QWERTYUIOP[]\\"),
                [("caps", 1.75)] + letters("ASDFGHJKL;'") + [("return", 1.75)],
                [("⇧", 2.25)] + letters("ZXCVBNM,./") + [("⇧r", 2.25)],
                [("fn", 1), ("⌃", 1), ("⌥", 1), ("⌘", 1.25), ("space", 5), ("⌘r", 1.25), ("⌥r", 1)],
            ]
        case .jis:
            [
                letters("1234567890-^¥") + [("delete", 1.5)],
                [("tab", 1.5)] + letters("QWERTYUIOP@[") + [("return", 1)],
                [("⌃", 1.75)] + letters("ASDFGHJKL;:]") + [("return2", 0.75)],
                [("⇧", 2.25)] + letters("ZXCVBNM,./_") + [("⇧r", 1.25)],
                [
                    ("caps", 1), ("⌥", 1), ("⌘", 1.25), ("英数", 1.25), ("space", 3.5), ("かな", 1.25), ("⌘r", 1.25),
                    ("fn", 1),
                ],
            ]
        }
    }
}

extension Shortcut {
    /// キーボードの図での表記
    var cap: String {
        let special = [
            "left": "←", "right": "→", "up": "↑", "down": "↓", "escape": "esc",
            "\\": KeyLayout.detected == .jis ? "¥" : "\\",
        ]
        return special[name] ?? (name.count == 1 || function != nil ? name.uppercased() : name)
    }
    var held: String { (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") }
    /// VoiceOver での読み上げ用
    var spoken: String {
        ([control ? "Control" : nil, option ? "Option" : nil, shift ? "Shift" : nil] as [String?]).compactMap(\.self)
            .joined(separator: " ") + " " + label.filter { !"⌃⌥⇧".contains($0) }
    }
}

extension KeyAction {
    fileprivate var face: (text: String?, symbol: String) {
        switch self {
        case .whole: (nil, "arrow.left.and.line.vertical.and.arrow.right")
        case .reconvert: (nil, "arrow.trianglehead.counterclockwise")
        case .back: (nil, "arrowtriangle.left.fill")
        case .forward: (nil, "arrowtriangle.right.fill")
        case .deleteClause: (nil, "delete.left")
        case .hiragana: ("あ", "")
        case .katakana: ("ア", "")
        case .wideRoman: ("Ａ", "")
        case .roman: ("A", "")
        }
    }
}

struct KeyboardPicture: View {
    let bindings: KeyBindings
    /// 強調表示する操作で、nil の場合はすべて同じ強さで表示する
    var focus: KeyAction?
    /// 強調表示する、割り当てを変更できないキー
    var fixed: [String] = []
    var recording: KeyAction?
    private let layout = KeyLayout.detected
    @Environment(\.colorSchemeContrast) private var contrast
    private let unit: CGFloat = 34, gap: CGFloat = 4

    private static let glyph = [
        "delete": "delete.left", "tab": "arrow.right.to.line", "caps": "capslock", "return": "return", "⇧": "shift",
        "⇧r": "shift", "fn": "globe", "⌃": "control", "⌥": "option", "⌥r": "option", "⌘": "command", "⌘r": "command",
    ]
    /// 割り当てを変更できない操作に使うキー
    private static let used: Set = ["space", "←", "→", "return", "esc", "英数", "かな"]

    private var held: String { (focus ?? recording).flatMap { bindings[$0]?.held } ?? "⌃" }
    private func width(_ w: CGFloat) -> CGFloat { w * (unit + gap) - gap }

    var body: some View {
        VStack(alignment: .leading, spacing: gap) {
            HStack(spacing: gap) {
                key("esc", 1.5, height: unit * 0.55)
                ForEach(1...12, id: \.self) { key("F\($0)", 1, height: unit * 0.55) }
                blank(width(1), unit * 0.55)
            }
            ForEach(Array(layout.rows.enumerated()), id: \.offset) { i, row in
                HStack(spacing: gap) {
                    ForEach(row, id: \.0) { key($0.0, $0.1, height: unit) }
                    if i == 4 {
                        key("←", 1, height: (unit - 2) / 2).frame(height: unit, alignment: .bottom)
                        VStack(spacing: 2) {
                            key("↑", 1, height: (unit - 2) / 2)
                            key("↓", 1, height: (unit - 2) / 2)
                        }
                        key("→", 1, height: (unit - 2) / 2).frame(height: unit, alignment: .bottom)
                    }
                }
                .zIndex(Double(-i))
            }
        }
        .settles(focus)
        // 同じ内容を下の一覧で読み上げるため、図は対象外にする
        .accessibilityHidden(true)
    }

    private func blank(_ w: CGFloat, _ h: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.05)).frame(width: w, height: h)
    }

    /// JIS 配列の return は、上下の段をつなげた形にする
    private func shape(_ name: String, _ height: CGFloat) -> UnevenRoundedRectangle {
        let r: CGFloat = height < 24 ? 5 : 6
        let isJoined = layout == .jis
        return UnevenRoundedRectangle(
            cornerRadii: .init(
                topLeading: isJoined && name == "return2" ? 0 : r, bottomLeading: r,
                bottomTrailing: isJoined && name == "return" ? 0 : r, topTrailing: isJoined && name == "return2" ? 0 : r
            ))
    }

    @ViewBuilder private func key(_ raw: String, _ w: CGFloat, height: CGFloat) -> some View {
        let name = raw == "return2" ? "return" : raw
        let isSmall = height < 24
        // 同じキーに複数の操作がある場合は、focus の操作、⌃ を使う操作の順に優先する
        let mine = KeyAction.allCases.filter { bindings[$0]?.cap == name }
        let action = mine.first { $0 == focus } ?? mine.first { bindings[$0]?.held == "⌃" } ?? mine.first
        let isUsed = Self.used.contains(name)
        let isHeld = name.count == 1 && "⌃⌥⇧".contains(name) && held.contains(name)
        let isCalled = fixed.contains(name)
        let isRecording = recording != nil && mine.contains { $0 == recording }
        let isLit = action != nil && !isRecording
        let isDimmed = focus != nil && action != focus || !fixed.isEmpty || recording != nil
        // JIS 配列の return の上段は、下段とつながるよう隙間の分だけ伸ばす
        let extra: CGFloat = layout == .jis && raw == "return" ? gap : 0
        let fill =
            isLit
            ? Color.lit(contrast).opacity(isDimmed ? 0.3 : 1)
            : isHeld
                ? Color.accentColor.opacity(0.22)
                : isCalled ? Color.primary.opacity(0.75) : Color.primary.opacity(isUsed ? 0.13 : 0.05)
        ZStack {
            shape(raw, height).fill(fill).frame(height: height + extra).frame(height: height, alignment: .top)
            if isHeld { shape(raw, height).strokeBorder(Color.accentColor, lineWidth: 1.5) }
            if isRecording {
                shape(raw, height).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            }
            if let action, isLit {
                Group {
                    if let t = action.face.text {
                        Text(t).font(.system(size: isSmall ? 10 : 15, weight: .medium))
                    } else {
                        Image(systemName: action.face.symbol).font(.system(size: isSmall ? 9 : 12, weight: .semibold))
                    }
                }
                .foregroundStyle(.white).offset(y: isSmall ? 0 : 4)
                if !isSmall {
                    Text(name).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.leading, 5)
                        .padding(.top, 3)
                }
            } else if raw != "return2", name != "space", name != "↑", name != "↓", name.first != "F" || name.count == 1
            {
                let ink =
                    isCalled
                    ? Color(nsColor: .windowBackgroundColor)
                    : isHeld ? Color.accentColor : Color.primary.opacity(isUsed ? 0.8 : 0.3)
                if let g = Self.glyph[name] {
                    Image(systemName: g).font(.system(size: 10, weight: .medium)).foregroundStyle(ink)
                } else {
                    Text(name).font(.system(size: name.count > 1 ? 9 : 11, weight: .medium)).foregroundStyle(ink)
                }
            }
        }
        .frame(width: width(w), height: height)
    }
}
