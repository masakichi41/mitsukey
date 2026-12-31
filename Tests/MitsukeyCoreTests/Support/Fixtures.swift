@testable import MitsukeyCore

// 多くのテストで使う台本と、台本から値を作る関数

let park = "今日/きょう は 公園/こうえん に 行く/いく"
let parkLists = [
    "こうえんにいく": ["公園に行く", "公演に行く", "公園にいく"], "こうえんに": ["公園に", "公演に", "講演に", "高遠に"],
    "いく": ["行く", "逝く", "往く"], "きょうは": ["今日は", "京は"], "こうえんにい": ["公園にい"], "く": ["九", "区"], "こうえん": ["公園", "講演"],
    "にいく": ["に行く"],
]
let kikan = ["きかん": ["機関", "期間", "帰還", "既刊", "気管", "器官"]]
/// 「公園に」の変換が不確かな状態
func doubtfulPark() -> Rig {
    var r = Rig(park, parkLists)
    r.others["きょうはこうえんにいく"] = [Rig.words("今日/きょう は 公演/こうえん に 行く/いく")]
    r.type("kyouhakouennniiku")
    return r
}

/// 確定した文（書式: 来週/らいしゅう の）
func learned(_ script: String) -> [Learned] {
    Rig.words(script).map { Learned($0.surface, $0.reading, isChosen: false) }
}

/// 以前に確定した文を、順に覚えた状態
func phrases(_ all: [Learned]...) -> Phrases {
    var p = Phrases()
    all.forEach { p.add($0) }
    return p
}

func phrases(_ script: String) -> Phrases { phrases(learned(script)) }

extension ReadingStats {
    /// どの位置も同じ値の、読みモデルの出力
    static func flat(_ count: Int, end: Double = 0) -> ReadingStats {
        ReadingStats(
            next: .init(repeating: .init(end: end, particle: 0, entropy: 0, best: 0), count: count),
            logp: .init(repeating: 0, count: count))
    }
}
