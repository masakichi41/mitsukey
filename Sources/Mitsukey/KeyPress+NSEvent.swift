import AppKit
import MitsukeyCore

extension KeyPress {
    init(_ e: NSEvent) {
        let m = e.modifierFlags
        let typed = e.characters.flatMap { $0.count == 1 ? $0.first : nil }
        self.init(
            code: e.keyCode, shift: m.contains(.shift), control: m.contains(.control), option: m.contains(.option),
            command: m.contains(.command),
            // JIS キーボード固有のキーは、修飾キーを除いた文字を取得できない場合がある
            isKeypad: m.contains(.numericPad), base: e.characters(byApplyingModifiers: [])?.first ?? typed, typed: typed
        )
    }
}

extension Shortcut {
    /// NSMenuItem に設定する値
    var modifiers: NSEvent.ModifierFlags { [control ? .control : [], option ? .option : [], shift ? .shift : []] }
    var equivalent: String {
        let special = [
            "return": "\r", "enter": "\u{3}", "tab": "\t", "space": " ", "delete": "\u{8}", "forwarddelete": "\u{7F}",
            "escape": "\u{1B}",
        ]
        let arrows = [
            "up": NSUpArrowFunctionKey, "down": NSDownArrowFunctionKey, "left": NSLeftArrowFunctionKey,
            "right": NSRightArrowFunctionKey, "home": NSHomeFunctionKey, "end": NSEndFunctionKey,
            "pageup": NSPageUpFunctionKey, "pagedown": NSPageDownFunctionKey,
        ]
        let code = function.map { NSF1FunctionKey + $0 - 1 } ?? arrows[name]
        return special[name] ?? code.flatMap(UnicodeScalar.init).map(String.init) ?? name
    }
}

/// Session に渡さず、IME 本体だけが見るキー
extension KeyCode {
    static let kana: UInt16 = 104, r: UInt16 = 15, leftShift: UInt16 = 56, rightShift: UInt16 = 60
}
