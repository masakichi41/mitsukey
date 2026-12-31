import MitsukeyLink
import SwiftUI

struct EnginePane: View {
    let health: Health
    @State private var isOpen: Bool

    init(health: Health) {
        self.health = health
        _isOpen = State(initialValue: health != .fine)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 0) {
                HealthRow(health: health).padding(.horizontal, 14).padding(.vertical, 12)
                if isOpen {
                    Divider().padding(.horizontal, 12)
                    TallyTable().padding(.horizontal, 14).padding(.vertical, 10)
                }
                Divider().padding(.horizontal, 12)
                Button {
                    isOpen.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                        Text("詳細").font(.callout)
                        Spacer()
                    }
                    .foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 30).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityValue(isOpen ? "開いています" : "閉じています")
            }
            .background(BoxFill(), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Rim(), lineWidth: 0.5) }
            .settles(isOpen)
            .onChange(of: health) { if health != .fine { isOpen = true } }
            if EngineKind.hasMedium {
                VStack(alignment: .leading, spacing: 6) {
                    Caption("変換モデル")
                    ModelBlock()
                }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
    }
}

private struct HealthRow: View {
    let health: Health
    @Environment(SettingsModel.self) private var model
    @AppStorage(EngineKind.key, store: Host.store) private var engine = EngineKind.nano.rawValue
    @State private var isRestarting = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: health == .fine ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 22)).foregroundStyle(health == .fine ? Color.green : Color.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline)
                if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            switch health {
            case .stopped: Button("診断情報を書き出す…") { model.exportDiagnostics() }.buttonStyle(.borderedProminent)
            case .slow where EngineKind.hasMedium && engine == EngineKind.medium.rawValue:
                Button("標準モデルに切り替え") { engine = EngineKind.nano.rawValue }.buttonStyle(.borderedProminent)
            case .fine, .slow: EmptyView()
            }
            Button("再起動…") { restart() }.disabled(isRestarting)
        }
        .settles(health)
    }

    private var title: String {
        switch health {
        case .fine: "正常に動作しています"
        case .slow: "変換に時間がかかっています"
        case .stopped(let n, _): "変換が\(n)回停止しました"
        }
    }

    private var detail: String {
        switch health {
        case .fine, .slow(.unknown): ""
        case .slow(.load): "Macの負荷が高くなっています"
        case .slow(.memory): "メモリが不足しています"
        case .slow(.heat): "Macの温度が高くなっています"
        case .stopped(_, let t): t.map { "\($0.formatted(date: .omitted, time: .shortened))に自動で復旧しました" } ?? ""
        }
    }

    private func restart() {
        Task {
            guard await Ask.restart() else { return }
            isRestarting = true
            do { try await Host.restart() } catch { model.failure = error.localizedDescription }
            isRestarting = false
        }
    }
}

private struct TallyTable: View {
    @Environment(SettingsModel.self) private var model
    @AppStorage(EngineKind.key, store: Host.store) private var engine = EngineKind.nano.rawValue

    var body: some View {
        let kind = EngineKind.hasMedium ? EngineKind(rawValue: engine) ?? .nano : .nano
        let all = [("24時間", 24), ("7日", 7 * 24), ("全体", nil)].map { ($0.0, model.tally.sum(kind, hours: $0.1)) }
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                Color.clear.frame(height: 1)
                ForEach(all, id: \.0) {
                    Text($0.0).font(.callout).foregroundStyle(.secondary).frame(
                        width: 110, height: 24, alignment: .trailing)
                }
            }
            .accessibilityHidden(true)
            row("平均変換時間", all) { $0.averageText }
            row("動作率", all, isLow: { $0.isLow }) { $0.rateText }
            row("停止", all, isQuiet: { $0.stops == 0 }) { $0.stopsText }
        }
    }

    private func row(
        _ name: String, _ all: [(String, Tally)], isLow: @escaping (Tally) -> Bool = { _ in false },
        isQuiet: @escaping (Tally) -> Bool = { _ in false }, text: @escaping (Tally) -> String?
    ) -> some View {
        GridRow {
            HStack(spacing: 5) {
                Text(name).foregroundStyle(.secondary).accessibilityHidden(true)
                if name == "動作率" { RateInfo() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(all, id: \.0) { period, t in
                Text(text(t) ?? "—").monospacedDigit().fontWeight(isLow(t) ? .semibold : .regular)
                    .foregroundStyle(isLow(t) ? Color.orange : text(t) == nil || isQuiet(t) ? .secondary : .primary)
                    .frame(width: 110, height: 28, alignment: .trailing)
                    .accessibilityLabel("\(period)の\(name)").accessibilityValue(text(t) ?? "データなし")
            }
        }
    }
}

private struct RateInfo: View {
    @State private var isShown = false

    var body: some View {
        Button {
            isShown.toggle()
        } label: {
            Image(systemName: "info.circle").font(.system(size: 12)).foregroundStyle(.secondary).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("動作率の説明")
        .popover(isPresented: $isShown, arrowEdge: .trailing) {
            Text("\(Tally.onTimeLimit.formatted())秒以内に終わった変換の割合").font(.callout).fixedSize().padding(12)
        }
    }
}

private struct ModelBlock: View {
    @AppStorage(EngineKind.key, store: Host.store) private var engine = EngineKind.nano.rawValue

    var body: some View {
        Box {
            row(.nano, "標準", "")
            row(.medium, "高精度", "バッテリーの消費が増えます")
        }
        .settles(engine)
        .accessibilityElement(children: .contain).accessibilityLabel("変換モデル")
    }

    private func row(_ kind: EngineKind, _ name: String, _ note: String) -> some View {
        let isPicked = engine == kind.rawValue
        return Button {
            engine = kind.rawValue
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isPicked ? "largecircle.fill.circle" : "circle").font(.system(size: 16))
                    .foregroundStyle(isPicked ? Color.accentColor : Color.secondary.opacity(0.7))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    if !note.isEmpty { Text(note).font(.callout).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 12).padding(.vertical, 9).frame(minHeight: 40).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}
