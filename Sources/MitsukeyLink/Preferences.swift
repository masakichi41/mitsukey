import Carbon
import Foundation
import MitsukeyCore

/// 入力メニューと設定アプリで共有する、オンとオフの設定
public struct Switch: Sendable {
    public let key: String
    /// 入力メニューと設定アプリに表示する名前で、別の文言で表示する設定は持たない
    public let title: String
    let initial: Bool
    /// 旧設定名で、新しい名前の値が未設定の場合に引き継ぐ
    let former: String?

    init(key: String, title: String = "", initial: Bool, former: String? = nil) {
        (self.key, self.title, self.initial, self.former) = (key, title, initial, former)
    }

    public static let predicts = Switch(key: "predicts", title: "予測変換", initial: true, former: "suggests")
    public static let fixesTypos = Switch(key: "fixesTypos", title: "タイプミスを修正", initial: true, former: "suggests")
    public static let showsNotes = Switch(key: "showsNotes", title: "辞書を表示", initial: true)
    public static let showsEmoji = Switch(key: "showsEmoji", title: "絵文字", initial: true)
    /// Apple のユーザ辞書の語を変換に使う
    public static let usesDictionary = Switch(key: "usesDictionary", initial: true)
    public static let fullWidthDigits = Switch(key: "fullWidthDigits", title: "数字を全角入力", initial: false)
    /// 数字の全角と半角を、Apple 日本語入力の設定に合わせる
    public static let digitsFromApple = Switch(key: "digitsFromApple", initial: true)
    /// 句読点の種類を、Apple 日本語入力の設定に合わせる
    public static let punctuationFromApple = Switch(key: "punctuationFromApple", initial: true)
    /// 変換学習を無効にする（画面には、逆の意味の「変換学習」として表示する）
    public static let isPrivate = Switch(key: "isPrivate", initial: false)
    public static let checksForUpdates = Switch(key: "checksForUpdates", title: "アップデートを自動で確認", initial: true)
    /// 選択中の文節を区別して表示しないアプリ（Ghostty など）向け
    public static let marksClause = Switch(key: "marksClause", title: "文節の背景色", initial: true)
    /// ←→ で選択した文節の後ろに、そのまま入力できる
    public static let editsInPlace = Switch(key: "editsInPlace", title: "文節を直接編集", initial: true)

    public static let all = [
        predicts, fixesTypos, showsNotes, showsEmoji, usesDictionary, fullWidthDigits, digitsFromApple,
        punctuationFromApple, isPrivate, marksClause, editsInPlace, checksForUpdates,
    ]

    public func initial(in store: UserDefaults) -> Bool {
        former.flatMap { store.object(forKey: $0) as? Bool } ?? initial
    }
    public func isOn(in store: UserDefaults) -> Bool { store.object(forKey: key) as? Bool ?? initial(in: store) }
}

extension Punctuation {
    public static let key = "punctuation"
}

/// Apple 日本語入力の設定（読み取り専用）
public enum AppleInput {
    public static let digitsKey = "JIMPrefFullWidthNumeralCharactersKey", punctuationKey = "JIMPrefPunctuationTypeKey"
    /// 未変更の項目は保存されないため、Apple 日本語入力の初期値（全角）とみなす
    /// JIMPrefVersionKey もない場合は、未使用か読み取り不可のため半角にする
    public static func isFullWidth(_ saved: Bool?, in store: UserDefaults = store) -> Bool {
        saved ?? (store.object(forKey: "JIMPrefVersionKey") != nil)
    }
    /// UserDefaults はスレッドセーフで、ほかのアプリの設定もサンドボックス外からは読める
    nonisolated(unsafe) public static let store =
        UserDefaults(suiteName: "com.apple.inputmethod.Kotoeri") ?? UserDefaults()
}

/// 数字と句読点の、現在有効な設定
public struct Marks: Equatable, Sendable {
    public let fullWidthDigits: Bool, punctuation: Punctuation

    public init(_ store: UserDefaults, apple: UserDefaults = AppleInput.store) {
        fullWidthDigits =
            Switch.digitsFromApple.isOn(in: store)
            ? AppleInput.isFullWidth(apple.object(forKey: AppleInput.digitsKey) as? Bool, in: apple)
            : Switch.fullWidthDigits.isOn(in: store)
        punctuation =
            Punctuation(
                rawValue: Switch.punctuationFromApple.isOn(in: store)
                    ? apple.integer(forKey: AppleInput.punctuationKey) : store.integer(forKey: Punctuation.key))
            ?? .standard
    }
}

extension KeyBindings {
    public init(_ store: UserDefaults) {
        self.init(saved: store.dictionary(forKey: Self.key) as? [String: String] ?? [:])
    }
    public func save(to store: UserDefaults) {
        if saved.isEmpty { store.removeObject(forKey: Self.key) } else { store.set(saved, forKey: Self.key) }
    }
}

extension EngineKind {
    public static let key = "engine"

    /// medium は配布物に含まれず、手動で配置した場合だけ選択できる
    public static var hasMedium: Bool {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return FileManager.default.fileExists(
            atPath: support.appendingPathComponent("Mitsukey/Models/medium/config.json").path)
    }

    public var title: String { self == .nano ? "標準（nano）" : "高精度（medium）" }
}

/// 設定アプリとアップデーターから IME 本体への依頼
/// URL を開く Apple Event を使うと、未起動でも配信され、ユーザーの許可も不要になる
public enum Errand: Codable, Equatable, Sendable {
    case resetLearning, showKeys
    case readDictionary
    /// アップデートのために終了する
    case requestExit
    case forget(Word)
    case restore(Word)

    public static let eventClass = AEEventClass(kInternetEventClass), eventID = AEEventID(kAEGetURL)

    public var event: NSAppleEventDescriptor {
        let e = NSAppleEventDescriptor(
            eventClass: Self.eventClass, eventID: Self.eventID, targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        e.setParam(
            NSAppleEventDescriptor(
                string: (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""),
            forKeyword: keyDirectObject)
        return e
    }

    public init?(_ event: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
            let e = try? JSONDecoder().decode(Self.self, from: Data(text.utf8))
        else { return nil }
        self = e
    }
}
