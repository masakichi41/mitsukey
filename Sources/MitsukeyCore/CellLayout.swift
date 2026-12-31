/// Ghostty が未確定文字列を描画する位置（renderer/State.zig の Preedit.range と同じ計算）
public struct CellLayout: Equatable {
    /// 表示される先頭の UTF-16 位置と、その桁（入りきらない場合は開始位置より左の負の値）
    public var visible: Int, column: Int
    private let text: [Unicode.Scalar]

    /// room は未確定文字列の開始位置から右端までの桁数（不明なら nil）
    public init(_ text: String, room: Int?) {
        self.text = Array(text.unicodeScalars)
        visible = 0
        column = 0
        guard let room, room > 0, Self.cells(text) > room else { return }
        var width = 0
        var i = self.text.count
        while width <= room {
            i -= 1
            width += Self.cells(self.text[i])
        }
        visible = self.text[..<i].reduce(0) { $0 + $1.utf16.count }
        column = room - width
    }

    /// UTF-16 の範囲を桁に変換する（省略された部分は除く）
    public func columns(_ range: Range<Int>) -> Range<Int> {
        func at(_ n: Int) -> Int {
            var seen = 0
            var cells = 0
            for c in text where seen < max(n, visible) {
                if seen >= visible { cells += Self.cells(c) }
                seen += c.utf16.count
            }
            return column + cells
        }
        return at(range.lowerBound)..<at(range.upperBound)
    }

    public static func cells(_ s: some StringProtocol) -> Int { s.unicodeScalars.reduce(0) { $0 + cells($1) } }
    private static func cells(_ c: Unicode.Scalar) -> Int {
        c.value < 0x80 || (0xFF61...0xFF9F).contains(c.value)
            ? 1 : c.properties.isGraphemeExtend || c.value == 0x200D ? 0 : 2
    }
}
