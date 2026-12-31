import SwiftUI

/// ガラスのつまみを動かして項目を選ぶ、セグメント形式の部品
/// 半角と全角を見分けられるよう、選択中の文字は大きさや太さを変えず、色だけで示す
struct Lens: View {
    let name: String
    let options: [(shown: String, spoken: String)]
    @Binding var pick: Int
    /// 先頭の「既定」を選択しているときに、実際に有効な項目
    let active: Int
    @Environment(\.accessibilityReduceMotion) private var isCalm
    /// ドラッグ中のつまみの左端
    @State private var drag: CGFloat?
    private static let width: CGFloat = 42, height: CGFloat = 32

    var body: some View {
        let near = drag.map(nearest) ?? pick
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                Text(options[i].shown).font(.system(size: i == 0 ? 13 : 16))
                    .foregroundStyle(style(i, near: near))
                    .frame(width: Self.width, height: Self.height).contentShape(.rect)
                    .onTapGesture { choose(i) }
                    .accessibilityLabel(options[i].spoken).accessibilityAddTraits(
                        i == pick ? [.isButton, .isSelected] : .isButton
                    ).accessibilityAction { choose(i) }
            }
        }
        .background(alignment: .leading) {
            Capsule().fill(Color.clear).frame(width: Self.width, height: Self.height)
                .glassEffect(.regular.interactive(), in: .capsule)
                .overlay { Capsule().strokeBorder(Rim(opacity: 0), lineWidth: 1) }
                .offset(x: drag ?? CGFloat(pick) * Self.width)
        }
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { v in
                    let x = CGFloat(pick) * Self.width + v.translation.width
                    let last = CGFloat(options.count - 1) * Self.width
                    drag = x < 0 ? x * 0.3 : x > last ? last + (x - last) * 0.3 : x
                }
                .onEnded { v in choose(nearest(CGFloat(pick) * Self.width + v.predictedEndTranslation.width)) }
        )
        .padding(3)
        .background(Well(), in: .capsule)
        .overlay { Capsule().strokeBorder(Rim(opacity: 0), lineWidth: 0.5) }
        .contentShape(.focusEffect, .capsule)
        .focusable(interactions: .activate)
        .onKeyPress(.leftArrow) {
            choose(max(pick - 1, 0))
            return .handled
        }
        .onKeyPress(.rightArrow) {
            choose(min(pick + 1, options.count - 1))
            return .handled
        }
        .accessibilityElement(children: .contain).accessibilityLabel(name)
    }

    private func style(_ i: Int, near: Int) -> AnyShapeStyle {
        if i == near { return AnyShapeStyle(LensInk()) }
        return pick == 0 && i == active ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
    }

    private func nearest(_ x: CGFloat) -> Int { min(max(Int((x / Self.width).rounded()), 0), options.count - 1) }
    private func choose(_ i: Int) {
        withAnimation(isCalm ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.86)) {
            pick = i
            drag = nil
        }
    }
}

/// アクセントカラーはユーザーが変更できるため、コントラスト比が 4.5 になるまで黒か白に近づける
private struct LensInk: ShapeStyle {
    func resolve(in e: EnvironmentValues) -> Color {
        guard e.colorSchemeContrast != .increased else { return .primary }
        let isDark = e.colorScheme == .dark
        // つまみの輝度（実測値）
        let glass = isDark ? 0.089 : 0.87
        for by in stride(from: 0, to: 1, by: 0.05) {
            let ink = Color.accentColor.mix(with: isDark ? .white : .black, by: by)
            let c = ink.resolve(in: e)
            let light = 0.2126 * Double(c.linearRed) + 0.7152 * Double(c.linearGreen) + 0.0722 * Double(c.linearBlue)
            if (max(light, glass) + 0.05) / (min(light, glass) + 0.05) >= 4.5 { return ink }
        }
        return .primary
    }
}
