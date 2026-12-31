import Foundation
import Testing

@testable import MitsukeyLink

/// クラッシュログから診断情報に写す内容
///
/// ログの形はシステムが決めるため、想定と違っても、書き出しを止めたり余計な内容を写したりしないこと
@Suite struct DiagnosticsCrashTests {
    private static let typed = "ひみつの文章"

    private static func report(_ body: [String: Any]) throws -> String {
        "{\"app_name\":\"Mitsukey\"}\n"
            + String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    }

    private static func text(_ crash: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: crash), as: UTF8.self)
    }

    /// 写す項目の値が文字列や数値でなければ、中身を見ずに捨てる（入れ子の中に入力した文字があっても出ない）
    @Test func nestedValuesAreDropped() throws {
        let nested: [String: Any] = ["note": Self.typed, "list": [Self.typed]]
        let crash = try #require(
            Diagnostics.crash(
                try Self.report([
                    "procName": nested, "bug_type": [Self.typed], "modelCode": "Mac16,10",
                    "bundleInfo": ["CFBundleShortVersionString": nested, "CFBundleVersion": "17"],
                    "osVersion": ["train": [Self.typed], "build": "26C62"],
                    "exception": ["type": nested, "signal": "SIGABRT"],
                    "termination": ["namespace": [nested], "code": 6],
                    "faultingThread": 0,
                    "threads": [["frames": [["imageOffset": nested, "symbol": [Self.typed], "symbolLocation": 8]]]],
                    "lastExceptionBacktrace": [["symbol": nested, "imageOffset": 3]],
                ])))
        #expect(try !Self.text(crash).contains(Self.typed))
        // 文字列と数値の項目は残る
        #expect(crash["modelCode"] as? String == "Mac16,10")
        #expect((crash["app"] as? [String: String]) == ["CFBundleVersion": "17"])
        #expect((crash["os"] as? [String: String]) == ["build": "26C62"])
        #expect((crash["exception"] as? [String: String]) == ["signal": "SIGABRT"])
        #expect((crash["termination"] as? [String: Int]) == ["code": 6])
        let frames = try #require(crash["frames"] as? [[String: Any]])
        #expect(frames.count == 1)
        #expect(frames[0]["symbolLocation"] as? Int == 8)
        #expect(frames[0].count == 1)
    }

    /// 異常終了したスレッドが分からないログでも、ほかの項目は書き出す
    @Test(arguments: [nil, -1, 5]) func unknownFaultingThreadLeavesFramesEmpty(_ thread: Int?) throws {
        var body: [String: Any] = [
            "procName": "Mitsukey", "threads": [["frames": [["imageOffset": 9, "symbol": "main", "imageIndex": 0]]]],
        ]
        body["faultingThread"] = thread
        let crash = try #require(Diagnostics.crash(try Self.report(body)))
        #expect(crash["procName"] as? String == "Mitsukey")
        #expect((crash["frames"] as? [Any])?.isEmpty == true)
        #expect((crash["exceptionFrames"] as? [Any])?.isEmpty == true)
    }

    /// 無限再帰のログは数万フレームになるため、原因が分かる先頭だけを写す
    @Test func deepStacksAreCut() throws {
        let frames = (0..<5000).map { ["imageOffset": $0, "symbol": "recurse", "imageIndex": 0] as [String: Any] }
        let crash = try #require(
            Diagnostics.crash(
                try Self.report([
                    "faultingThread": 0, "threads": [["frames": frames]], "lastExceptionBacktrace": frames,
                    "usedImages": [["name": "Mitsukey", "uuid": "ABC"]],
                ])))
        let kept = try #require(crash["frames"] as? [[String: Any]])
        #expect(kept.count == 60)
        #expect(kept.first?["imageOffset"] as? Int == 0)
        #expect(kept.first?["image"] as? String == "Mitsukey")
        #expect((crash["exceptionFrames"] as? [Any])?.count == 60)
    }

    /// 見出しだけのログや、本体が JSON でないログは写さない
    @Test(arguments: ["", "{\"app_name\":\"Mitsukey\"}", "{\"app_name\":\"Mitsukey\"}\nひみつの文章", "見出し\n[1, 2]"])
    func unreadableReportsAreSkipped(_ text: String) {
        #expect(Diagnostics.crash(text) == nil)
    }
}
