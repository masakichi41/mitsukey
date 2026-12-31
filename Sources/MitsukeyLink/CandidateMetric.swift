import Foundation
import MitsukeyCore

/// 候補ウィンドウの寸法で、Apple 日本語入力（macOS 27.3、文字サイズ16）に合わせる
/// 設定アプリの見本も同じ値で描く
public enum CandidateMetric {
    public static let row: CGFloat = 28, radius: CGFloat = 14, fullWidth: CGFloat = 294
    public static let fontSize: CGFloat = 16
    public static let gapRatio: CGFloat = 0.3
    public static let compactInset: CGFloat = 8, fullInset: CGFloat = 16
    public static let screenMargin: CGFloat = 6

    /// Apple 日本語入力は非表示の候補も幅に含めるため、よくある長さで近い幅になる値にしている
    public static func width(_ popup: Popup, widest: CGFloat) -> CGFloat {
        if popup.isFull { return max(fullWidth, widest + 142) }
        return compactWidth(
            isShort: popup.rows.allSatisfy { $0.words.reading.count <= 2 && $0.text.count <= 2 }, widest: widest)
    }

    /// 番号のない小さいウィンドウの幅で、isShort はすべての候補が2文字以内の場合
    public static func compactWidth(isShort: Bool, widest: CGFloat) -> CGFloat {
        isShort ? 89 : max(134, widest + (widest > 150 ? 46 : 76))
    }
}
