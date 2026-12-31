import MitsukeyLink
import SwiftUI

extension View {
    /// 「視差効果を減らす」が有効な場合は、移動や拡大を使わず短いフェードにする
    func settles<V: Equatable>(_ value: V) -> some View { modifier(Settles(value: value)) }

    /// 設定をまとめる角丸の枠
    func boxed() -> some View {
        background(BoxFill(), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Rim(), lineWidth: 0.5) }
    }
}

extension AppStorage where Value == Bool {
    /// IME 本体と共有する設定で、未設定の場合は旧設定名の値か初期値になる
    init(_ item: Switch) { self.init(wrappedValue: item.initial(in: IME.store), item.key, store: IME.store) }
}

private struct Settles<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var isCalm
    let value: V
    func body(content: Content) -> some View {
        content.animation(isCalm ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 1), value: value)
    }
}

extension Color {
    /// ダークモードで「コントラストを上げる」が有効だと、アクセントカラー上の白い文字が読めなくなる
    static func lit(_ contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? Color(nsColor: .selectedContentBackgroundColor) : .accentColor
    }

    /// ダークモードで「コントラストを上げる」が有効だと、アクセントカラーの文字が読みにくくなる
    static func picked(_ contrast: ColorSchemeContrast) -> Color { contrast == .increased ? .primary : .accentColor }
}

struct Well: ShapeStyle {
    func resolve(in e: EnvironmentValues) -> some ShapeStyle {
        Color.primary.opacity((e.colorScheme == .dark ? 0.07 : 0.045) * (e.colorSchemeContrast == .increased ? 2 : 1))
    }
}

struct BoxFill: ShapeStyle {
    func resolve(in e: EnvironmentValues) -> some ShapeStyle {
        Color.primary.opacity(e.colorScheme == .dark ? 0.06 : 0.035)
    }
}

struct Rim: ShapeStyle {
    var opacity = 0.06
    func resolve(in e: EnvironmentValues) -> some ShapeStyle {
        Color.primary.opacity(e.colorSchemeContrast == .increased ? 0.6 : opacity)
    }
}

struct Caption: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

struct Box<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows.indices, id: \.self) { i in
                    if i > 0 { Divider().padding(.horizontal, 12) }
                    rows[i]
                }
            }
        }
        .boxed()
    }
}

struct Row<Trailing: View>: View {
    let title: String
    var note = ""
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !note.isEmpty {
                    Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 40)
    }
}
