import Testing

@testable import MitsukeyCore

/// 文節の区切りは Apple の日本語入力に合わせる
@Suite struct ClauseTests {
    private static func words(_ s: String) -> [Word] {
        s.split(separator: " ").map { w in
            let p = w.split(separator: "/")
            return Word(String(p[0]), String(p.last!))
        }
    }

    @Test(arguments: [
        // 名詞と「する」、「て」の後の動詞は区切り、「ている」は区切らない
        ("資料/しりょう を 確認/かくにん し て ください", "資料を|確認|して|ください"),
        ("設定/せってい を する 予定/よてい です", "設定を|する|予定です"),
        ("調査/ちょうさ し て い ます", "調査|しています"),
        ("本/ほん を 3/さん 冊/さつ 借り/かり て き ました", "本を|3冊|借りて|きました"),
        ("見/み て ほしい", "見て|ほしい"),
        ("お願い/おねがい し ます", "お願い|します"), ("高い/たかい し 重い/おもい", "高いし|重い"),
        ("ご相談/ごそうだん ください", "ご相談|ください"), ("目的/もくてき に よって", "目的に|よって"), ("使い/つかい きれ ない", "使いきれない"),
        // 連続した名詞は区切り、1文字の接尾語、助数詞、接頭語は区切らない
        ("ワーク/わーく シャツ/しゃつ 等/とう で", "ワーク|シャツ等で"), ("新/しん 機能/きのう の 説明/せつめい", "新機能の|説明"),
        ("設立/せつりつ 後/ご の サポート/さぽーと", "設立後の|サポート"), ("その 後/ご 、 進学/しんがく し た", "その後、|進学|した"),
        ("ショッピング/しょっぴんぐ モール/もーる で", "ショッピング|モールで"), ("ク ロー ド コード で", "クロードコードで"),
        // 「こと」「そう」「という」は区切る
        ("行か/いか ない こと も ある", "行かない|ことも|ある"), ("雨/あめ が 降り/ふり そう だ から", "雨が|降り|そうだから"),
        ("明日/あした という 話/はなし", "明日と|いう|話"), ("これ について 話す/はなす", "これに|ついて|話す"),
        ("戦略/せんりゃく ではない だろう か", "戦略では|ないだろうか"),
        // 複数の助詞や助動詞がつながった語は、前の語に付ける
        ("資料/しりょう とかを 見る/みる", "資料とかを|見る"), ("便利/べんり なのか 聞く/きく", "便利なのか|聞く"),
        // 変換エンジンが1語で返したもの
        ("仕入れに行き/しいれにいき ます", "仕入れに|行きます"), ("ご飯を食べ/ごはんをたべ まし た", "ご飯を|食べました"),
        // 連続した記号は1文節にし、1つだけなら前の語に付ける
        ("了解/りょうかい ・ ・ ・", "了解|・・・"), ("東京/とうきょう ・ 大阪/おおさか", "東京・|大阪"),
        // 句読点は前の語に付ける
        ("雨/あめ です 。", "雨です。"), ("「 雨/あめ 」 と 言う/いう", "「雨」と|言う"),
    ]) func clausesFollowApple(_ words: String, _ expected: String) {
        let w = Self.words(words)
        let clauses = ClauseSplitter.split(w)
        #expect(clauses.map(\.surface).joined(separator: "|") == expected)
        #expect(clauses.flatMap { $0 }.reading == w.reading)
        #expect(ClauseSplitter.cut(ClauseSplitter.cut(w)) == ClauseSplitter.cut(w))
    }

    /// 読みの短い語（ユーザ辞書の「よ → という」など）は分割しない
    @Test func shortReadingsAreNotCut() {
        for (s, r) in [("という", "よ"), ("ではない", "で"), ("によって", "に")] {
            #expect(ClauseSplitter.cut([Word(s, r)]) == [Word(s, r)])
        }
    }

    /// 大きな区切りは、助詞などで終わる箇所だけ
    @Test func phrases() {
        let c = ClauseSplitter.split(Self.words("会議/かいぎ の 資料/しりょう を 確認/かくにん し て ください"))
        #expect(
            zip(c, c.dropFirst()).map { ClauseSplitter.isPhraseBoundary($0.last!, $1[0]) } == [
                true, true, false, false,
            ])
    }

    @Test func punctuationIsAStopWhileSelecting() {
        var r = Rig(
            "雨/あめ です 、 傘/かさ を 。",
            ["あめです、": ["雨です、"], "かさを。": ["傘を。"], "あめです": ["雨です"], "かさを": ["傘を"], "、": ["、"], "。": ["。"]])
        r.type("amedesu,kasawo.")
        #expect(r.shown == "雨です、傘を。")
        r.key(.left)
        #expect(r.shown == "雨です、傘を|[。]")
        r.key(.left)
        #expect(r.shown == "雨です、|[傘を]|。")
        r.key(.left)
        #expect(r.shown == "雨です|[、]|傘を。")
        r.key(.left)
        #expect(r.shown == "[雨です]|、傘を。")
        r.keys(.enter, .enter)
        #expect(r.inserted == ["雨です、傘を。"])
    }
}
