import MitsukeyCore
import MitsukeyLink
import SwiftUI

/// どちらに登録された語かを知らなくても探せるよう、検索では学習とユーザ辞書の両方を対象にする
struct DictionaryPane: View {
    @Environment(SettingsModel.self) private var model
    @AppStorage(Switch.usesDictionary.key, store: Host.store) private var usesDictionary = Switch.usesDictionary
        .initial(in: Host.store)
    @AppStorage(DictionaryStatus.key, store: Host.store) private var status: DictionaryStatus?
    @State private var isUser = false
    /// 自動で学習した語も表示する
    @State private var showsAll = false
    @State private var search = ""
    @State private var sort = Order.last
    @State private var isReversed = false
    /// 確認ダイアログの代わりに取り消しの操作を用意するため、直前に削除した語を保持する
    @State private var forgotten: Word?

    enum Order: String {
        case reading = "読み"
        case surface = "変換"
        case last = "最後に使用"
    }

    var body: some View {
        // 変換エンジンがファイルを更新するまでの間も、削除した語を表示しない
        let learned = sorted(model.learned.matching(search).filter { $0.word != forgotten })
        let chosen = learned.filter(\.isPicked)
        let registered =
            usesDictionary
            ? model.dictionary.matching(search).sorted { Self.isBefore($0.word.reading, $1.word.reading) } : []
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Picker("種類", selection: $isUser) {
                    Text("学習").tag(false)
                    Text(
                        !usesDictionary
                            ? "ユーザ辞書" : status?.failure != nil ? "ユーザ辞書 ⚠︎" : "ユーザ辞書 \(model.dictionary.count)"
                    ).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().disabled(!search.isEmpty)
                SearchField(text: $search)
            }
            VStack(spacing: 0) {
                if !search.isEmpty {
                    list(learned.isEmpty && registered.isEmpty ? "結果なし" : nil) {
                        if !chosen.isEmpty {
                            GroupBar(title: "選んだ語") { EmptyView() }
                            learnedRows(chosen)
                        }
                        if chosen.count < learned.count {
                            GroupBar(title: "自動で学習した語") { EmptyView() }
                            learnedRows(learned.filter { !$0.isPicked })
                        }
                        if !registered.isEmpty {
                            GroupBar(title: "ユーザ辞書") {
                                EditButton(title: "編集…").controlSize(.small).accessibilityLabel("ユーザ辞書を編集")
                            }
                            registeredRows(registered)
                        }
                    }
                } else if !isUser {
                    scope(chosen: chosen.count, all: learned.count)
                    HStack(spacing: 0) {
                        header(.reading).frame(width: 210, alignment: .leading)
                        header(.surface).frame(maxWidth: .infinity, alignment: .leading)
                        header(.last).frame(width: 84, alignment: .trailing)
                        Color.clear.frame(width: 34, height: 1)
                    }
                    .padding(.horizontal, 12).frame(height: 28)
                    Divider()
                    let shown = showsAll ? learned : chosen
                    list(shown.isEmpty ? (showsAll ? "学習した語はありません" : "選んだ語はありません") : nil) { learnedRows(shown) }
                } else if isSynced {
                    HStack(spacing: 0) {
                        Text("読み").frame(width: 210, alignment: .leading)
                        Text("語句")
                        Spacer()
                    }
                    .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 12).frame(height: 28)
                    Divider()
                    list(registered.isEmpty ? "登録した語はありません" : nil) { registeredRows(registered) }
                } else {
                    unavailableView
                }
            }
            .frame(height: 330)
            .background(BoxFill(), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Rim(), lineWidth: 0.5) }
            .clipShape(.rect(cornerRadius: 12))
            .overlay(alignment: .bottom) { if let w = forgotten { undo(w).padding(.bottom, 10).transition(.opacity) } }
            .settles(forgotten)
            Group { if isUser, search.isEmpty { userFooter } else { LearnFooter { forgotten = nil } } }.frame(
                height: 24)
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
        .settles(isSynced)
    }

    private var isSynced: Bool { usesDictionary && status?.failure == nil }

    private func list(_ empty: String?, @ViewBuilder rows: () -> some View) -> some View {
        ScrollView { LazyVStack(spacing: 0, content: rows) }
            .overlay { if let empty { Text(empty).foregroundStyle(.secondary) } }
    }

    private func scope(chosen: Int, all: Int) -> some View {
        HStack(spacing: 4) {
            Menu {
                Picker("範囲", selection: $showsAll) {
                    Text("選んだ語（\(chosen.formatted())）").tag(false)
                    Text("すべて（\(all.formatted())）").tag(true)
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 4) {
                    Text(showsAll ? "すべて \(all.formatted())" : "選んだ語 \(chosen.formatted())")
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.semibold)).contentShape(.rect)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(showsAll ? "すべて \(all)語" : "選んだ語 \(chosen)語")
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            Spacer()
        }
        .padding(.horizontal, 12).frame(height: 32).background(Color.primary.opacity(0.04))
    }

    private func learnedRows(_ all: [WordEntry]) -> some View {
        ForEach(all) { w in
            LearnedRow(entry: w) { forget(w.word) }
            Divider().padding(.leading, 12)
        }
    }

    /// ユーザ辞書の編集はシステム設定で行うため、削除ボタンを置かない
    private func registeredRows(_ all: [WordEntry]) -> some View {
        ForEach(all) { w in
            HStack(spacing: 0) {
                Text(w.word.reading).lineLimit(1).frame(width: 210, alignment: .leading)
                Text(w.word.surface).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 30).padding(.horizontal, 12)
            .accessibilityElement(children: .combine)
            Divider().padding(.leading, 12)
        }
    }

    /// ユーザ辞書が無効の場合と、読み込めない場合に表示する
    private var unavailableView: some View {
        VStack(spacing: 10) {
            Image(systemName: usesDictionary ? "exclamationmark.triangle.fill" : "character.book.closed.ja").font(
                .system(size: 34)
            ).foregroundStyle(usesDictionary ? Color.orange : Color.secondary).accessibilityHidden(true)
            Text(usesDictionary ? "ユーザ辞書を読み込めません" : "Appleのユーザ辞書").font(.headline)
            Button {
                if usesDictionary { model.ask(.readDictionary) } else { usesDictionary = true }
            } label: {
                Text(usesDictionary ? "再試行" : "同期").frame(minWidth: 60)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var userFooter: some View {
        HStack(spacing: 8) {
            if isSynced {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("\(model.dictionary.count)語を同期中").foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            Spacer()
            if isSynced { Button("同期を停止") { usesDictionary = false } }
            EditButton(title: "ユーザ辞書を編集…")
        }
    }

    private static func isBefore(_ a: String, _ b: String) -> Bool {
        a.localizedStandardCompare(b) == .orderedAscending
    }

    private func sorted(_ all: [WordEntry]) -> [WordEntry] {
        // all は新しい順に並んでいる
        let up =
            switch sort {
            case .last: all
            case .reading: all.sorted { Self.isBefore($0.word.reading, $1.word.reading) }
            case .surface: all.sorted { Self.isBefore($0.word.surface, $1.word.surface) }
            }
        return isReversed ? up.reversed() : up
    }

    private func header(_ o: Order) -> some View {
        let isPicked = sort == o
        return Button {
            if isPicked {
                isReversed.toggle()
            } else {
                sort = o
                isReversed = false
            }
        } label: {
            HStack(spacing: 3) {
                Text(o.rawValue)
                if isPicked {
                    Image(systemName: isReversed ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
                }
            }
            .font(.subheadline.weight(isPicked ? .semibold : .regular)).foregroundStyle(
                isPicked ? Color.primary : Color.secondary
            ).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("\(o.rawValue)で並べ替え").accessibilityValue(
            isPicked ? (isReversed ? "逆順" : "正順") : "")
    }

    private func undo(_ w: Word) -> some View {
        HStack(spacing: 12) {
            Text("“\(w.surface)”を削除しました").lineLimit(1)
            Button("取り消す") {
                model.ask(.restore(w))
                forgotten = nil
            }.buttonStyle(.link).keyboardShortcut("z")
        }
        .padding(.horizontal, 14).frame(height: 34).frame(maxWidth: 420).fixedSize()
        .glassEffect(.regular, in: .capsule)
        .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
    }

    private func forget(_ w: Word) {
        model.ask(.forget(w))
        forgotten = w
        AccessibilityNotification.Announcement("“\(w.surface)”を削除しました").post()
    }
}

private struct GroupBar<Action: View>: View {
    let title: String
    @ViewBuilder let action: Action
    var body: some View {
        HStack {
            Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            action
        }
        .padding(.horizontal, 12).frame(height: 34)
        .background(Well())
    }
}

private struct EditButton: View {
    let title: String
    var body: some View {
        Button {
            Host.openKeyboardSettings(.textReplacements)
        } label: {
            Label(title, systemImage: "arrow.up.forward").labelStyle(.titleAndIcon)
        }
        .accessibilityHint("システム設定を開きます")
    }
}

private struct LearnedRow: View {
    let entry: WordEntry, forget: () -> Void
    @State private var isHot = false

    var body: some View {
        HStack(spacing: 0) {
            Group {
                Text(entry.word.reading).lineLimit(1).frame(width: 210, alignment: .leading)
                Text(entry.word.surface).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(entry.last.map(Self.when) ?? "").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 84, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)
            Button(action: forget) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(
                    isHot ? Color.red : Color.secondary.opacity(0.55))
            }
            .buttonStyle(.plain).frame(width: 34, alignment: .trailing).onHover { isHot = $0 }.help("削除")
            .accessibilityLabel("\(entry.word.surface)を削除")
        }
        .frame(height: 30).padding(.horizontal, 12)
    }

    private static func when(_ d: Date) -> String {
        let minutes = Int(-d.timeIntervalSinceNow / 60)
        let calendar = Calendar.current
        if minutes < 1 { return "たった今" }
        if minutes < 60 { return "\(minutes)分前" }
        if minutes < 600 { return "\(minutes / 60)時間前" }
        if calendar.isDateInToday(d) { return "今日" }
        if calendar.isDateInYesterday(d) { return "昨日" }
        let isThisYear = calendar.isDate(d, equalTo: Date(), toGranularity: .year)
        return d.formatted(isThisYear ? .dateTime.month().day() : .dateTime.year().month(.defaultDigits).day())
    }
}

struct SearchField: View {
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("検索", text: $text).textFieldStyle(.plain).focused($isFocused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel("検索文字列を消去")
            }
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(Well(), in: .capsule)
        .overlay {
            Capsule().strokeBorder(
                isFocused ? AnyShapeStyle(Color.accentColor.opacity(0.7)) : AnyShapeStyle(Rim(opacity: 0)),
                lineWidth: isFocused ? 2.5 : 0.5)
        }
        // ⌘F で検索欄にフォーカスするための、非表示のボタン
        .background { Button("検索") { isFocused = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true) }
        .defaultFocus($isFocused, true)
        .onAppear { isFocused = true }
    }
}

private struct LearnFooter: View {
    let cleared: () -> Void
    @Environment(SettingsModel.self) private var model
    @AppStorage(Switch.isPrivate.key, store: Host.store) private var isPrivate = Switch.isPrivate.initial(
        in: Host.store)

    var body: some View {
        HStack(spacing: 8) {
            Toggle("変換学習", isOn: Binding(get: { !isPrivate }, set: { isPrivate = !$0 })).toggleStyle(.switch)
                .controlSize(.small).accessibilityLabel("変換学習")
            Spacer()
            Button("リセット…", role: .destructive) {
                Task {
                    if await Ask.reset() {
                        model.ask(.resetLearning)
                        cleared()
                    }
                }
            }.disabled(model.learned.isEmpty)
        }
    }
}
