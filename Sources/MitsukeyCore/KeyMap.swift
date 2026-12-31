/// AppKit に依存しないキー入力
public struct KeyPress: Sendable, Equatable {
    /// 仮想キーコード
    public var code: UInt16
    public var shift = false, control = false, option = false, command = false, isKeypad = false
    /// base は修飾キーを除いた文字、typed は実際に入力された文字
    public var base: Character?, typed: Character?
    public init(
        code: UInt16, shift: Bool = false, control: Bool = false, option: Bool = false, command: Bool = false,
        isKeypad: Bool = false, base: Character? = nil, typed: Character? = nil
    ) {
        self.code = code
        self.shift = shift
        self.control = control
        self.option = option
        self.command = command
        self.isKeypad = isKeypad
        self.base = base
        self.typed = typed
    }
}

/// 固定の割り当ては Apple の KeySetting_Default.plist に合わせている（テストで確認）
extension Key {
    /// IME で処理しないキーは nil
    /// ⌃B・⌃F・⌃W の初期値はシェルに合わせ、editsInPlace が false なら Apple と同じ動作にする
    public init?(_ p: KeyPress, bindings: KeyBindings = KeyBindings(), editsInPlace: Bool = false) {
        if let s = try? Shortcut.read(p).get() {
            if let a = bindings.user(of: s), editsInPlace || !a.needsEditsInPlace {
                guard let k = a.key else { return nil }
                self = k
                return
            }
            if bindings.isFreed(s) { return nil }
        }
        guard let k = Key.fixed(p) else { return nil }
        self = k
    }

    /// 割り当てを変更できないキー
    static func fixed(_ p: KeyPress) -> Key? {
        if p.command { return nil }
        if let k = special(p) { return p.control ? nil : k }
        guard let base = ascii(p.base), base.isASCII else { return nil }
        if p.control { return p.shift || p.option ? nil : control(base) }
        if p.option { return option(base, p.shift) }
        // JIS キーボードの Shift+ろ は半角にする（「ろ」だけなら全角の＿）
        if base == "_", p.shift { return .option("_", shift: true) }
        guard let c = ascii(p.typed), let v = c.asciiValue, (0x21...0x7E).contains(v) else { return nil }
        return p.isKeypad ? .keypad(c) : .char(c)
    }

    /// JIS キーボードの ¥ を US キーボードの \ として扱う
    static func ascii(_ c: Character?) -> Character? { c == "¥" ? "\\" : c }

    private static func special(_ p: KeyPress) -> Key? {
        switch p.code {
        case 36, 76: .enter
        case 48: p.shift ? .shiftTab : .tab
        case 49: p.option ? .optionSpace : p.shift ? .shiftSpace : .space
        case 51: p.option ? .optionBackspace : .backspace
        case 117: .delete
        case 53: .escape
        case 123: p.shift ? .shiftLeft : p.option ? .optionLeft : .left
        case 124: p.shift ? .shiftRight : p.option ? .optionRight : .right
        case 125: p.shift ? .pageDown : .down
        case 126: p.shift ? .pageUp : .up
        case 116: .pageUp
        case 121: .pageDown
        case 115: .home
        case 119: .end
        case 97: .script(.hiragana)
        case 98: .script(.katakana)
        case 101: .script(.wideRoman)
        // F8 は KeySetting_Default.plist に無いが、Apple の日本語入力では半角英字になる
        case 100, 109: .script(.roman)
        default: nil
        }
    }

    private static func control(_ base: Character) -> Key? {
        switch base {
        case "j": .script(.hiragana)
        case "k": .script(.katakana)
        case "l": .script(.wideRoman)
        case ";", "'", "a": .script(.roman)
        case "h": .backspace
        case "m": .enter
        case "[": .escape
        case "n", "x": .down
        case "p", "e": .up
        case "b", "s": .left
        case "f", "d": .right
        case "i", "q": .shiftLeft
        case "o", "w": .shiftRight
        case "v": .pageDown
        case "r": .pageUp
        default: nil
        }
    }

    private static func option(_ base: Character, _ shift: Bool) -> Key {
        switch base {
        case "z" where !shift: .script(.hiragana)
        case "x" where !shift: .script(.katakana)
        case "c" where !shift: .script(.wideRoman)
        case "a" where !shift, "s" where !shift: .script(.roman)
        case "i": shift ? .pageUp : .up
        case "j": shift ? .shiftLeft : .left
        case "l": shift ? .pageDown : .down
        case "m": shift ? .shiftRight : .right
        default: .option(base, shift: shift)
        }
    }
}
