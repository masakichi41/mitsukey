import AppKit
import MitsukeyCore
import MitsukeyLink

/// 名前と意味は Apple 日本語入力に合わせる
enum Settings {
    private static let store = UserDefaults.standard

    static func isOn(_ s: Switch) -> Bool { s.isOn(in: store) }
    static func toggle(_ s: Switch) { store.set(!isOn(s), forKey: s.key) }
    /// Apple 日本語入力の設定に連動している場合は、連動を解除する
    static func toggleDigits() {
        let isWide = Marks(store).fullWidthDigits
        store.set(false, forKey: Switch.digitsFromApple.key)
        store.set(!isWide, forKey: Switch.fullWidthDigits.key)
    }

    static var editsInPlace: Bool { isOn(.editsInPlace) }
    static var isPrivate: Bool { isOn(.isPrivate) }
    /// キー入力のたびに UserDefaults を読まないよう、変更の通知を受けて更新する
    private(set) static var bindings = KeyBindings(store)
    static func reloadBindings() { bindings = KeyBindings(store) }
    static var engine: EngineKind {
        get {
            store.string(forKey: EngineKind.key) == EngineKind.medium.rawValue && EngineKind.hasMedium ? .medium : .nano
        }
        set { store.set(newValue.rawValue, forKey: EngineKind.key) }
    }

    static var options: Session.Options {
        var o = Session.Options()
        let marks = Marks(store)
        o.fullWidthDigits = marks.fullWidthDigits
        o.punctuation = marks.punctuation
        o.predicts = isOn(.predicts)
        o.fixesTypos = isOn(.fixesTypos)
        o.showsEmoji = isOn(.showsEmoji)
        o.editsInPlace = editsInPlace
        o.use(Shared.words.words, hides: !isOn(.usesDictionary))
        return o
    }

    static var link: EngineClient.Settings {
        var s = EngineClient.Settings()
        s.kind = engine
        s.words = Shared.words.words
        s.usesWords = isOn(.usesDictionary)
        s.learns = !isPrivate
        s.showsEmoji = isOn(.showsEmoji)
        return s
    }
}
