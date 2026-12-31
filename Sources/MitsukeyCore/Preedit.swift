public struct Preedit: Sendable, Equatable {
    public struct Part: Sendable, Equatable {
        public var text: String
        public var isFocused: Bool
    }
    public var parts: [Part] = []
    /// UTF-16 単位（文節の選択中はその文節全体）
    public var selection = 0..<0
    public init() {}
    init(parts: [Part], selection: Range<Int>) {
        self.parts = parts
        self.selection = selection
    }
    public var text: String { parts.map(\.text).joined() }
    /// 選択中の文節か編集箇所（UTF-16 単位）
    public var focused: Range<Int>? {
        guard let i = parts.firstIndex(where: \.isFocused) else { return nil }
        let from = parts[..<i].reduce(0) { $0 + $1.text.utf16.count }
        return from..<(from + parts[i].text.utf16.count)
    }
}
