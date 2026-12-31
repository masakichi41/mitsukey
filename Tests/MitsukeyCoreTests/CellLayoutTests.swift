import Testing

@testable import MitsukeyCore

@Suite struct CellLayouts {
    private let text = "今日は友達と公園に行く"

    @Test func fitsInTheLine() {
        for room in [nil, 22, 40] {
            let l = CellLayout(text, room: room)
            #expect(l.columns(3..<6) == 6..<12, "\(room)")
            #expect(l.columns(0..<11) == 0..<22, "\(room)")
        }
        #expect(CellLayout("commitして", room: nil).columns(6..<8) == 6..<10)
    }

    /// Ghostty 1.4.0 は、残り11桁なら「と公園に行く」を1桁左から描画する
    @Test func hidesTheHead() {
        let l = CellLayout(text, room: 11)
        #expect(l.visible == 5)
        #expect(l.column == -1)
        #expect(l.columns(9..<11) == 7..<11)
        // 「友達と」は最後の1文字だけが見え、「今日は」は見えない
        #expect(l.columns(3..<6) == -1..<1)
        #expect(l.columns(0..<3) == -1..<(-1))
        // 後ろの6文字でちょうど埋まる場合は、その前の1文字も左にはみ出して描画される
        #expect(CellLayout(text, room: 12).columns(4..<6) == -2..<2)
    }

    /// 絵文字は UTF-16 で2単位
    @Test func countsUTF16() { #expect(CellLayout("🙏です", room: nil).columns(2..<4) == 2..<6) }
}
