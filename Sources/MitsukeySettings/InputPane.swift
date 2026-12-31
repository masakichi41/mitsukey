import MitsukeyCore
import MitsukeyLink
import SwiftUI

struct InputPane: View {
    var body: some View {
        VStack(spacing: 16) {
            Box {
                InputRow(.predicts) { on in
                    TypedSample(text: "おつかれ")
                    CandidateSample(rows: [.init(text: "お疲れ様です")], isOn: on)
                }
                InputRow(.fixesTypos) { on in
                    TypedSample(text: "こんいちは")
                    CandidateSample(rows: [.init(text: "こんにちは", isCorrected: true)], isOn: on)
                }
                InputRow(.showsNotes) { on in
                    CandidateSample(rows: [.init(text: "寿司")], selected: 0, hasBook: on)
                    NoteSample().opacity(on ? 1 : 0)
                }
                InputRow(.showsEmoji) { on in
                    TypedSample(text: "すし")
                    CandidateSample(rows: [.init(text: "🍣")], isOn: on)
                }
                InputRow(.marksClause) { on in TerminalSample(isMarked: on) }
            }
            MarksBox()
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
    }
}

/// 「既定」は Apple 日本語入力の設定に従い、見本には実際に入力される文字を表示する
private struct MarksBox: View {
    @AppStorage(Switch.fullWidthDigits.key, store: Host.store) private var isFull = Switch.fullWidthDigits.initial(
        in: Host.store)
    @AppStorage(Switch.digitsFromApple.key, store: Host.store) private var digitsFromApple = Switch.digitsFromApple
        .initial(in: Host.store)
    @AppStorage(Punctuation.key, store: Host.store) private var punctuation = 0
    @AppStorage(Switch.punctuationFromApple.key, store: Host.store) private var punctuationFromApple = Switch
        .punctuationFromApple.initial(in: Host.store)
    // 読み取り専用
    @AppStorage(AppleInput.digitsKey, store: AppleInput.store) private var appleIsFull: Bool?
    @AppStorage(AppleInput.punctuationKey, store: AppleInput.store) private var applePunctuation = 0

    private static let kinds: [(Punctuation, String)] = [
        (.standard, "読点と句点"), (.both, "カンマとピリオド"), (.comma, "カンマと句点"), (.period, "読点とピリオド"),
    ]
    private static let initial = (shown: "既定", spoken: "既定（Appleの日本語入力の設定）")

    var body: some View {
        let full = digitsFromApple ? AppleInput.isFullWidth(appleIsFull) : isFull
        let kind = Punctuation(rawValue: punctuationFromApple ? applePunctuation : punctuation) ?? .standard
        let place = 1 + (Self.kinds.firstIndex { $0.0 == kind } ?? 0)
        Box {
            row("数字", full ? "１２時３０分" : "12時30分") {
                Lens(
                    name: "数字", options: [Self.initial, ("12", "半角"), ("１２", "全角")],
                    pick: Binding(
                        get: { digitsFromApple ? 0 : isFull ? 2 : 1 },
                        set: {
                            digitsFromApple = $0 == 0
                            if $0 > 0 { isFull = $0 == 2 }
                        }), active: full ? 2 : 1)
            }
            row("句読点", "はい\(kind.marks.prefix(1))どうぞ\(kind.marks.suffix(1))") {
                Lens(
                    name: "句読点", options: [Self.initial] + Self.kinds.map { ($0.0.marks, $0.1) },
                    pick: Binding(
                        get: { punctuationFromApple ? 0 : place },
                        set: {
                            punctuationFromApple = $0 == 0
                            if $0 > 0 { punctuation = Self.kinds[$0 - 1].0.rawValue }
                        }), active: place)
            }
        }
    }

    private func row(_ name: String, _ sample: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 0) {
            Text(name).frame(width: 150, alignment: .leading).accessibilityHidden(true)
            TypedSample(text: sample).contentTransition(.opacity)
            Spacer(minLength: 8)
            control()
        }
        .padding(.horizontal, 14).frame(height: 52)
    }
}

private struct InputRow<Sample: View>: View {
    private let item: Switch, sample: (Bool) -> Sample
    @AppStorage private var isOn: Bool

    init(_ item: Switch, @ViewBuilder sample: @escaping (Bool) -> Sample) {
        self.item = item
        self.sample = sample
        _isOn = AppStorage(wrappedValue: item.initial(in: Host.store), item.key, store: Host.store)
    }

    var body: some View {
        HStack(spacing: 0) {
            Text(item.title).frame(width: 150, alignment: .leading).accessibilityHidden(true)
            HStack(spacing: 8) { sample(isOn) }
            Spacer(minLength: 8)
            Toggle(item.title, isOn: $isOn).toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
        .padding(.horizontal, 14).frame(height: 52)
        .settles(isOn)
    }
}
