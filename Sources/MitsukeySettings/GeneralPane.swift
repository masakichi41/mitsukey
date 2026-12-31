import MitsukeyCore
import MitsukeyLink
import SwiftUI

struct GeneralPane: View {
    @Environment(SettingsModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Box {
                    SourceRow()
                    DictionaryRow()
                }
                if !model.isAdded {
                    Label("入力内容は外部に送信されません", systemImage: "lock.fill")
                        .font(.callout).foregroundStyle(.secondary).padding(.leading, 12)
                }
            }
            VersionBox()
            HStack {
                Button("ライセンス") { model.attempt { try await Host.openNotices() } }.buttonStyle(.link)
                Spacer()
                Button("アンインストール…", role: .destructive) { uninstall() }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
    }

    private func uninstall() {
        Task {
            guard let deletesLearning = await Ask.uninstall(isFromBrew: Host.isFromBrew) else { return }
            do { try await Host.uninstall(deletesLearning: deletesLearning) } catch {
                model.failure = error.localizedDescription
            }
        }
    }
}

private struct SourceRow: View {
    @Environment(SettingsModel.self) private var model

    var body: some View {
        switch model.source {
        case .missing:
            Row(title: "入力ソースに追加") {
                Button {
                    model.add()
                } label: {
                    Text("追加").frame(minWidth: 44)
                }
                .buttonStyle(.borderedProminent)
            }
        case .waiting:
            Row(title: "入力ソースに追加") {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("システム設定で許可してください").foregroundStyle(.secondary)
                }
            }
        case .denied:
            Row(title: "入力ソースに追加", note: "許可されませんでした") {
                Button("再試行") { model.add() }.buttonStyle(.borderedProminent)
            }
        case .fresh: Row(title: "入力ソース", note: Host.switchHint) { StatusMark(kind: .good, text: "追加済み") }
        case .added: Row(title: "入力ソース") { StatusMark(kind: .good, text: "追加済み") }
        }
    }
}

private struct DictionaryRow: View {
    @Environment(SettingsModel.self) private var model
    @AppStorage(Switch.usesDictionary.key, store: Host.store) private var isOn = Switch.usesDictionary.initial(
        in: Host.store)
    @AppStorage(DictionaryStatus.key, store: Host.store) private var status: DictionaryStatus?

    var body: some View {
        Row(title: "ユーザ辞書") {
            if !isOn {
                StatusMark(kind: .off, text: "オフ")
            } else if status?.failure != nil {
                StatusMark(kind: .bad, text: "読み込めません")
            } else if model.dictionary.isEmpty {
                StatusMark(kind: .off, text: "登録なし")
            } else {
                StatusMark(kind: .good, text: "\(model.dictionary.count)語を同期中")
            }
        }
    }
}

private struct StatusMark: View {
    enum Kind { case good, bad, off }
    let kind: Kind, text: String

    var body: some View {
        HStack(spacing: 5) {
            switch kind {
            case .good: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .bad: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case .off: EmptyView()
            }
            Text(text).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct VersionBox: View {
    @AppStorage(UpdateStatus.key, store: Host.store) private var saved: UpdateStatus?
    @AppStorage(Switch.checksForUpdates.key, store: Host.store) private var checks = Switch.checksForUpdates.initial(
        in: Host.store)

    var body: some View {
        let status = saved?.seen(from: Host.version)
        Box {
            Row(title: "バージョン \(Host.version)", note: Host.canUpdate ? note(status) : "") {
                if Host.canUpdate { actions(status) }
            }
            if Host.canUpdate {
                Row(title: Switch.checksForUpdates.title) {
                    Toggle(Switch.checksForUpdates.title, isOn: $checks).toggleStyle(.switch).controlSize(.small)
                        .labelsHidden()
                }
            }
        }
    }

    private func note(_ s: UpdateStatus?) -> String {
        guard let s else { return "" }
        return switch s.state {
        case .latest: "最新のMitsukeyがインストールされています"
        case .available: "\(s.version ?? "")が利用可能"
        case .ready: "\(s.version ?? "")をインストール中…"
        // 自動での確認の失敗は知らせない（手動の場合は Sparkle の画面が知らせる）
        case .failed: ""
        }
    }

    @ViewBuilder private func actions(_ s: UpdateStatus?) -> some View {
        HStack(spacing: 10) {
            if s?.version != nil, let notes = s?.notes { Link("変更点", destination: notes) }
            switch s?.state {
            case .ready: ProgressView().controlSize(.small)
            case .available:
                Button("アップデート…") { Updates.run(.check, in: Host.url) }.buttonStyle(.borderedProminent)
            default: Button("今すぐ確認") { Updates.run(.check, in: Host.url) }
            }
        }
    }
}
