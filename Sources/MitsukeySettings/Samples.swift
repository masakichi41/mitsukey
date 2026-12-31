import MitsukeyLink
import SwiftUI

// 設定画面に表示する見本で、寸法と色は実際の表示に合わせる

struct CandidateSample: View {
    struct Item: Identifiable, Equatable {
        var text: String
        var isCorrected = false
        var id: String { text }
    }

    let rows: [Item]
    var selected: Int?
    var hasBook = false
    var isOn = true
    @Environment(\.colorSchemeContrast) private var contrast
    private static let row = CandidateMetric.row, font = NSFont.systemFont(ofSize: CandidateMetric.fontSize)

    private var width: CGFloat {
        let widest = rows.map { ($0.text as NSString).size(withAttributes: [.font: Self.font]).width }.max() ?? 0
        return ceil(CandidateMetric.compactWidth(isShort: rows.allSatisfy { $0.text.count <= 2 }, widest: widest))
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, c in
                ZStack(alignment: .leading) {
                    if i == selected { RoundedRectangle(cornerRadius: 12).fill(Color.lit(contrast)).padding(2) }
                    Text(c.text).font(.system(size: 16)).foregroundStyle(i == selected ? Color.white : Color.primary)
                        .padding(.leading, 8)
                    if c.isCorrected || hasBook && i == selected {
                        Image(systemName: c.isCorrected ? "info.circle" : "book").font(.system(size: 11))
                            .foregroundStyle(i == selected ? Color.white : Color.primary)
                            .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 9)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: Self.row, maxHeight: Self.row, alignment: .leading)
                .opacity(isOn ? 1 : 0.18)
                .overlay(alignment: .bottom) {
                    if i != selected, i + 1 != selected, i + 1 < rows.count {
                        Rectangle().fill(Color(nsColor: .quinaryLabelColor)).frame(height: 1).padding(.horizontal, 8)
                    }
                }
            }
        }
        .frame(width: width)
        .glassEffect(.regular, in: .rect(cornerRadius: CandidateMetric.radius))
        .overlay {
            RoundedRectangle(cornerRadius: CandidateMetric.radius).strokeBorder(Rim(opacity: 0.12), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.18), radius: 9, y: 4)
        .opacity(isOn ? 1 : 0.5)
        .accessibilityHidden(true)
    }
}

struct TypedSample: View {
    let text: String
    var body: some View {
        HStack(spacing: 1) {
            Text(text).font(.system(size: 16)).overlay(alignment: .bottom) {
                Rectangle().fill(Color.primary.opacity(0.55)).frame(height: 1).offset(y: 1)
            }
            RoundedRectangle(cornerRadius: 1).fill(Color.accentColor).frame(width: 2, height: 20)
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}

struct NoteSample: View {
    var body: some View {
        HStack(spacing: 6) {
            Text("すし【寿司】").font(.custom("HiraKakuProN-W6", size: 12))
            Text("酢飯に魚などを…").font(.custom("HiraKakuProN-W3", size: 11)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).frame(height: 28)
        .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Rim(opacity: 0.12), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        .accessibilityHidden(true)
    }
}

/// 文節を区別して表示しないターミナルの見本
/// 選択中の文節の背景は、ClauseMarker（不透明度 0.22）より濃い 0.4 で描いている
struct TerminalSample: View {
    let isMarked: Bool
    private static let ink = Color(white: 0.92)
    var body: some View {
        HStack(spacing: 0) {
            Text("❯ ").foregroundStyle(Color(red: 0.55, green: 0.8, blue: 0.5))
            Text("明日の")
            Text("会議")
                .background {
                    if isMarked {
                        RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.4)).padding(.vertical, -1)
                    }
                }
                .overlay(alignment: .bottom) {
                    if isMarked { Capsule().fill(Color.accentColor).frame(height: 3).offset(y: 3) }
                }
            Text("は")
        }
        .font(.system(size: 14, design: .monospaced)).foregroundStyle(Self.ink)
        .overlay(alignment: .bottomLeading) {
            Rectangle().fill(Self.ink).frame(width: 84, height: 1).offset(x: 17, y: 2).opacity(isMarked ? 0 : 1)
        }
        .padding(.horizontal, 10).frame(width: 150, height: 28, alignment: .leading)
        .background(Color(red: 0.11, green: 0.12, blue: 0.14), in: .rect(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Rim(opacity: 0.15), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }
}
