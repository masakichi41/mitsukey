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

/// 仮想キーコード（Carbon の kVK_* と同じ値で、キーボードの配列によらない）
public enum KeyCode {
    public static let `return`: UInt16 = 36, enter: UInt16 = 76, tab: UInt16 = 48, space: UInt16 = 49
    public static let delete: UInt16 = 51, forwardDelete: UInt16 = 117, escape: UInt16 = 53
    public static let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126
    public static let pageUp: UInt16 = 116, pageDown: UInt16 = 121, home: UInt16 = 115, end: UInt16 = 119
    /// F1〜F20
    public static let function: [UInt16] = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
    ]
    public static let f6 = function[5], f7 = function[6], f8 = function[7], f9 = function[8], f10 = function[9]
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
        case KeyCode.return, KeyCode.enter: .enter
        case KeyCode.tab: p.shift ? .shiftTab : .tab
        case KeyCode.space: p.option ? .optionSpace : p.shift ? .shiftSpace : .space
        case KeyCode.delete: p.option ? .optionBackspace : .backspace
        case KeyCode.forwardDelete: .delete
        case KeyCode.escape: .escape
        case KeyCode.left: p.shift ? .shiftLeft : p.option ? .optionLeft : .left
        case KeyCode.right: p.shift ? .shiftRight : p.option ? .optionRight : .right
        case KeyCode.down: p.shift ? .pageDown : .down
        case KeyCode.up: p.shift ? .pageUp : .up
        case KeyCode.pageUp: .pageUp
        case KeyCode.pageDown: .pageDown
        case KeyCode.home: .home
        case KeyCode.end: .end
        case KeyCode.f6: .script(.hiragana)
        case KeyCode.f7: .script(.katakana)
        case KeyCode.f9: .script(.wideRoman)
        // F8 は KeySetting_Default.plist に無いが、Apple の日本語入力では半角英字になる
        case KeyCode.f8, KeyCode.f10: .script(.roman)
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
