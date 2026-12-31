import Foundation
import MitsukeyCore
import MitsukeyTestSupport
import Testing

@testable import MitsukeyLink

/// 設定アプリが、変換エンジンの保存ファイル（形式は engine/src/learned.rs）を読み込む
@Suite struct LearnedWordsTests {
    private let temp = TempFolder()
    private static let file = """
        # mitsume history 1
        はし\t橋\tword\t3\t1\t1000\t^\tをわ
        きかん\t帰館\tword\t2\t2\t3000\tつぎの\t$
        #前後\tきかん\t帰館\t2000\t^\tのよ
        \t人\t数字:Kanji\t1\t0\t900\t\t
        #絵文字\tごめん\t🙇 🙏
        #絵文字の時刻\tごめん\t2500 0
        #絵文字\tさくら\t🌸

        """

    static let full = (0..<10_000).map { "よみ\($0)\t表記\($0)\t語\t1\t0\t\($0 + 1)\t^\t$" }.joined(separator: "\n")

    /// 新しい順に並べ、前後の読みと数の書き方は除き、時刻の無い絵文字は最後にする
    @Test func readsWhatTheEngineSaved() {
        let items = LearnedWords.read(Self.file)
        #expect(
            items.map(\.word) == [
                Word("帰館", "きかん"), Word("🙇", "ごめん"), Word("橋", "はし"), Word("🙏", "ごめん"), Word("🌸", "さくら"),
            ])
        #expect(items.map { $0.last?.timeIntervalSince1970 } == [3000, 2500, 1000, nil, nil])
        #expect(items.map(\.source) == [.learned, .emoji, .learned, .emoji, .emoji])
        #expect(LearnedWords.read("").isEmpty)
        #expect(LearnedWords.read("壊れた\tファイル\n\n\t").isEmpty)
    }

    /// 変換のまま確定しただけの語は、通常の一覧に出さない
    @Test func tellsPickedWords() {
        let items = LearnedWords.read(
            "あめ\t雨\tword\t5\t0\t1000\t^\t$\nあめ\t飴\tword\t1\t1\t2000\t^\t$\n#絵文字\tごめん\t🙏\n#絵文字の時刻\tごめん\t3000\n")
        #expect(items.map { $0.word.surface + ($0.isPicked ? "○" : "") } == ["🙏○", "飴○", "雨"])
        #expect(items.matching("あめ").map(\.word.surface) == ["飴", "雨"])
    }

    /// 文字の種類や幅を区別せずに、読みと表記の両方で検索する
    @Test func findsByReadingAndSurface() throws {
        let words = try [("みつき", "Mitsukey、"), ("よろ", "ヨロシク。"), ("tel", "０９０")].map {
            WordEntry(try #require(UserWord($0, $1)))
        }
        let all = LearnedWords.read(Self.file) + words
        func found(_ s: String) -> [String] { all.matching(s).map(\.word.surface) }
        #expect(found("きか") == ["帰館"])
        #expect(found("キカ") == ["帰館"])
        #expect(found("帰") == ["帰館"])
        #expect(found(" 帰館 ") == ["帰館"])
        #expect(found("mitsu") == ["Mitsukey、"])
        #expect(found("ＭＩＴＳＵＫＥＹ，") == ["Mitsukey、"])
        #expect(found("よろしく") == ["ヨロシク。"])
        #expect(found("090") == ["０９０"])
        #expect(found("ごめん") == ["🙇", "🙏"])
        #expect(found("").count == all.count)
        #expect(found("無い語").isEmpty)
        // 読みと表記をまたいだ文字列には一致しない
        #expect(found("きかん帰館").isEmpty)
        #expect(words.allSatisfy { $0.source == .dictionary && $0.last == nil })
    }

    /// 上限まで学習した状態の一覧も、読み込んで絞り込める（かかる時間は Performance で確かめる）
    @Test func readsAFullList() {
        let items = LearnedWords.read(Self.full)
        #expect(items.count == 10_000)
        #expect(items.matching("記99").count == 111)
    }

    /// 変換エンジンが別名で書いて置き換えたファイルを、検知して読み直す
    @Test @MainActor func followsTheFile() async throws {
        let folder = temp.file("Learning")
        let file = folder.appendingPathComponent("history.tsv")
        let new = folder.appendingPathComponent("history.new")
        // フォルダが無い状態からの監視と、削除後の再作成にも対応する
        let learned = LearnedWords(folder)
        learned.reload()
        #expect(learned.items.isEmpty)
        for (text, count) in [(Self.file, 5), ("", 0), (Self.file, 5), (Self.file, 5)] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { if count == 5 { rename(folder.path, folder.path + "-old\(UUID().uuidString)") } }
            try Data(text.utf8).write(to: new)
            rename(new.path, file.path)
            await eventually { learned.items.count == count }
            #expect(learned.items.count == count, "\(text)")
        }
    }
}
