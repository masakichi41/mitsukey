import Foundation
import Testing

@testable import MitsukeyLink

@Suite struct CandidateMetricTests {
    @Test(
        arguments: [
            (true, 300.0, 89.0),
            // 短い候補は最小の幅にそろえる
            (false, 10.0, 134.0), (false, 58.0, 134.0),
            (false, 100.0, 176.0), (false, 150.0, 226.0),
            // 長い候補は右の余白を詰める
            (false, 151.0, 197.0), (false, 200.0, 246.0),
        ] as [(Bool, CGFloat, CGFloat)])
    func compactWidthFollowsTheWidestRow(isShort: Bool, widest: CGFloat, expected: CGFloat) {
        #expect(CandidateMetric.compactWidth(isShort: isShort, widest: widest) == expected)
    }
}
