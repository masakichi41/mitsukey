public enum Key: Sendable, Equatable {
    case char(Character)
    /// ⌥と Shift を除いた文字
    case option(Character, shift: Bool)
    case keypad(Character)
    case space, shiftSpace, optionSpace
    case enter, tab, shiftTab, escape, backspace, delete
    /// editsInPlace の場合は文節を削除する（それ以外は backspace と同じ）
    case optionBackspace
    /// editsInPlace の場合は1文字ずつ移動する（それ以外は←→と同じ）
    case optionLeft, optionRight
    /// ⌃A（全文再変換）
    case whole
    case left, right, up, down, shiftLeft, shiftRight, pageUp, pageDown, home, end
    case script(Script)
    /// Shift の単独押し
    case shiftTap
}
