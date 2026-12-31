/// キー割り当てを変更できる操作
public enum KeyAction: String, Sendable, CaseIterable {
    case whole, back, forward, deleteClause, hiragana, katakana, wideRoman, roman, reconvert

    public var title: String {
        switch self {
        case .whole: "文全体を変換"
        case .back: "1文字戻る"
        case .forward: "1文字進む"
        case .deleteClause: "文節を削除"
        case .hiragana: Script.hiragana.name
        case .katakana: Script.katakana.name
        case .wideRoman: Script.wideRoman.name
        case .roman: Script.roman.name
        case .reconvert: "再変換"
        }
    }

    public var initial: Shortcut {
        switch self {
        case .whole: "control+a"
        case .back: "control+b"
        case .forward: "control+f"
        case .deleteClause: "control+w"
        case .hiragana: "control+j"
        case .katakana: "control+k"
        case .wideRoman: "control+l"
        case .roman: "control+;"
        case .reconvert: "control+shift+r"
        }
    }

    var needsEditsInPlace: Bool { [.back, .forward, .deleteClause].contains(self) }

    /// 再変換はキー入力ではなく IME 本体への命令のため nil
    var key: Key? {
        switch self {
        case .whole: .whole
        case .back: .optionLeft
        case .forward: .optionRight
        case .deleteClause: .optionBackspace
        case .hiragana: .script(.hiragana)
        case .katakana: .script(.katakana)
        case .wideRoman: .script(.wideRoman)
        case .roman: .script(.roman)
        case .reconvert: nil
        }
    }
}

/// 割り当てに使えるキー（⌃ か ⌥ を含む組み合わせと、ファンクションキー）
public struct Shortcut: Sendable, Hashable {
    public private(set) var control = false, option = false, shift = false
    /// 修飾キーを除いた1文字、または names の名前
    public let name: String

    public enum Refusal: Error, Sendable { case command, needsModifier, unknown }

    private static let names: [UInt16: String] = {
        var m: [UInt16: String] = [
            KeyCode.return: "return", KeyCode.enter: "enter", KeyCode.tab: "tab", KeyCode.space: "space",
            KeyCode.delete: "delete", KeyCode.forwardDelete: "forwarddelete", KeyCode.escape: "escape",
            KeyCode.left: "left", KeyCode.right: "right", KeyCode.down: "down", KeyCode.up: "up",
            KeyCode.pageUp: "pageup", KeyCode.pageDown: "pagedown", KeyCode.home: "home", KeyCode.end: "end",
        ]
        for (i, code) in KeyCode.function.enumerated() { m[code] = "f\(i + 1)" }
        return m
    }()
    private static let codes = Dictionary(uniqueKeysWithValues: names.map { ($1, $0) })
    private static let labels = [
        "return": "return", "enter": "enter", "tab": "tab", "space": "スペース", "delete": "delete", "forwarddelete": "⌦",
        "escape": "esc", "left": "←", "right": "→", "down": "↓", "up": "↑",
        "pageup": "page up", "pagedown": "page down", "home": "home", "end": "end",
    ]

    /// ファンクションキーの番号
    public var function: Int? { name.count > 1 && name.hasPrefix("f") ? Int(name.dropFirst()) : nil }

    public static func read(_ p: KeyPress) -> Result<Shortcut, Refusal> {
        if p.command { return .failure(.command) }
        var s: Shortcut
        if let n = names[p.code] {
            s = Shortcut(name: n)
        } else {
            guard let c = Key.ascii(p.base), let v = c.asciiValue, (0x21...0x7E).contains(v) else {
                return .failure(.unknown)
            }
            s = Shortcut(name: c.lowercased())
        }
        s.control = p.control
        s.option = p.option
        s.shift = p.shift
        return p.control || p.option || s.function != nil ? .success(s) : .failure(.needsModifier)
    }

    private init(name: String) { self.name = name }

    /// 保存形式（control+shift+r）
    public init?(text: String) {
        var rest = Substring(text)
        var c = false
        var o = false
        var s = false
        while let m = ["control+", "option+", "shift+"].first(where: rest.hasPrefix) {
            if m == "control+" { c = true } else if m == "option+" { o = true } else { s = true }
            rest = rest.dropFirst(m.count)
        }
        let isKnown =
            Self.codes[String(rest)] != nil
            || rest.count == 1 && rest.first!.asciiValue.map { (0x21...0x7E).contains($0) } == true
                && rest == rest.lowercased()
        self.init(name: String(rest))
        control = c
        option = o
        shift = s
        guard isKnown, c || o || function != nil else { return nil }
    }

    public var text: String { (control ? "control+" : "") + (option ? "option+" : "") + (shift ? "shift+" : "") + name }
    /// 表示形式（⌃⇧R）
    public var label: String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (Self.labels[name] ?? name.uppercased())
    }

    /// ⌥ は Ghostty などのアプリが先に処理し、IME に届かないことがある
    public var mayNotArrive: Bool { option }

    var press: KeyPress {
        KeyPress(
            code: Self.codes[name] ?? .max, shift: shift, control: control, option: option,
            base: name.count == 1 ? name.first : nil)
    }
}

extension Shortcut: ExpressibleByStringLiteral {
    public init(stringLiteral s: String) { self.init(text: s)! }
}

/// 初期値から変更した割り当てだけを保存する
public struct KeyBindings: Sendable, Equatable {
    /// UserDefaults のキー名
    public static let key = "keys"
    /// 値が nil の操作は割り当てなし
    private var changed: [KeyAction: Shortcut?] = [:]

    public init() {}

    /// 読めない値と重複した値は割り当てなしにする
    public init(saved: [String: String]) {
        for (name, text) in saved {
            if let a = KeyAction(rawValue: name) { changed[a] = .some(text.isEmpty ? nil : Shortcut(text: text)) }
        }
        var seen: Set<Shortcut> = []
        for a in KeyAction.allCases { if let s = self[a], !seen.insert(s).inserted { changed[a] = .some(nil) } }
    }

    public var saved: [String: String] {
        Dictionary(uniqueKeysWithValues: changed.map { ($0.rawValue, $1?.text ?? "") })
    }

    /// 同じキーを使う操作があれば、そちらを割り当てなしにする
    public subscript(_ a: KeyAction) -> Shortcut? {
        get { changed[a] ?? a.initial }
        set {
            if let newValue, let other = user(of: newValue), other != a { self[other] = nil }
            changed[a] = newValue == a.initial ? nil : .some(newValue)
        }
    }

    func user(of s: Shortcut) -> KeyAction? { KeyAction.allCases.first { self[$0] == s } }

    public func action(for p: KeyPress) -> KeyAction? { (try? Shortcut.read(p).get()).flatMap(user) }

    /// 割り当てを外した ⌃A などが、Apple の日本語入力の機能（半角英字）に変わるのを防ぐ
    func isFreed(_ s: Shortcut) -> Bool { user(of: s) == nil && KeyAction.allCases.contains { $0.initial == s } }

    public enum Conflict: Sendable, Equatable {
        /// 割り当てると、その操作は割り当てなしになる
        case action(KeyAction)
        /// 変更できないキー（割り当てると、元の機能は使えなくなる）
        case fixed(String)
        /// 変更できないキーで、同じ機能のキーがほかにあるもの（⌃P と ↑）
        case same(String)
    }

    public func conflict(_ s: Shortcut, for a: KeyAction) -> Conflict? {
        if let other = user(of: s) { return other == a ? nil : .action(other) }
        if KeyAction.allCases.contains(where: { $0.initial == s }) { return nil }
        // 割り当てとは別に、IME 本体が再変換に使うキー
        if ["option+shift+r", "control+delete"].contains(s) { return .fixed(KeyAction.reconvert.title) }
        return Key.fixed(s.press).flatMap(\.meaning)
    }
}

extension Key {
    /// 設定画面に載せている機能はその名前、載せていない機能は同じ働きのキーで示す
    fileprivate var meaning: KeyBindings.Conflict? {
        switch self {
        case .enter: .fixed("確定")
        case .escape: .fixed("変換を取り消す")
        case .backspace, .delete: .fixed("削除")
        case .left, .right: .fixed("文節を選択")
        case .up: .same("↑")
        case .down: .same("↓")
        case .shiftLeft, .shiftRight: .fixed("文節の区切りを変更")
        case .pageUp: .same("page up")
        case .pageDown: .same("page down")
        case .home: .same("home")
        case .end: .same("end")
        case .tab: .same("tab")
        case .shiftTab: .same("⇧tab")
        case .space, .shiftSpace, .optionSpace: .fixed("スペースの入力")
        case .optionLeft: .fixed(KeyAction.back.title)
        case .optionRight: .fixed(KeyAction.forward.title)
        case .optionBackspace: .fixed(KeyAction.deleteClause.title)
        case .script(let s): .fixed(s.name)
        case .option(let c, let shift): RomajiTable.option(c, shift: shift).map { .fixed("「\($0)」の入力") }
        case .char, .keypad, .shiftTap, .whole: nil
        }
    }
}
