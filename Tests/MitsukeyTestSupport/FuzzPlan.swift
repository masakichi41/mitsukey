import Foundation

/// 乱数テストの回し方
///
/// 既定では、テストごとに決めた seed の乱数列を使う（回帰テストとして、毎回同じ操作を試す）
/// 別の操作を探すときは、環境変数で指定する
/// - MITSUKEY_FUZZ_SEED: 既定の列の代わりに、この値から作った列を試す
///   ラウンドごとに乱数を作り直すため、失敗したラウンドだけを再実行できる
/// - MITSUKEY_FUZZ_ROUND: MITSUKEY_FUZZ_SEED と合わせて指定し、そのラウンドだけを実行する
/// - MITSUKEY_FUZZ_ROUNDS: ラウンド数を何倍にするか（既定の列では、同じ列の続きを試す）
public enum FuzzPlan {
    static let seed = number("MITSUKEY_FUZZ_SEED")
    static let only = number("MITSUKEY_FUZZ_ROUND").map(Int.init)
    static let scale = max(1, number("MITSUKEY_FUZZ_ROUNDS").map(Int.init) ?? 1)

    /// 既定の乱数列を使っているか（各場面を通った回数は、既定の列でだけ確かめる）
    public static var isRegression: Bool { seed == nil }

    /// body を rounds 回呼ぶ
    ///
    /// at は失敗の報告に付ける文字列で、再現に必要な値が入っている
    /// body が false を返したら、そこで終える（1つの不具合で、大量の失敗を記録しないため）
    public static func run(
        seed base: UInt64, rounds: Int, _ body: (_ round: Int, _ dice: inout Dice, _ at: String) -> Bool
    ) {
        guard let seed else {
            var dice = Dice(seed: base)
            for round in 0..<rounds * scale where !body(round, &dice, "seed \(base) の \(round) ラウンド目") { return }
            return
        }
        for round in only.map({ [$0] }) ?? Array(0..<rounds * scale) {
            var dice = Dice(seed: mixed(seed, base, UInt64(round)))
            let at = "MITSUKEY_FUZZ_SEED=\(seed) MITSUKEY_FUZZ_ROUND=\(round) で再現（テストの seed \(base)）"
            if !body(round, &dice, at) { return }
        }
    }

    private static func number(_ name: String) -> UInt64? {
        ProcessInfo.processInfo.environment[name].flatMap { UInt64($0) }
    }

    /// 近い値からも、離れた乱数列になるようにする（SplitMix64）
    private static func mixed(_ values: UInt64...) -> UInt64 {
        values.reduce(0) { sum, v in
            var z = (sum ^ v) &+ 0x9E37_79B9_7F4A_7C15
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
