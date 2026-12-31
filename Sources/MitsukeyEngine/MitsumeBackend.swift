import CMitsukeyNative
import Foundation
import MitsukeyCore
import MitsukeyLink
import os

/// 入力内容は記録しない
private let log = Logger(category: "backend")

/// スレッドセーフではないため、1つのキューから呼ぶ
final class MitsumeBackend {
    private let engine: OpaquePointer

    /// threads が 0 の場合は自動
    init?(directory: URL, gpu: Bool, threads: Int32) {
        guard let e = mitsukey_engine_open(directory.path, gpu, threads) else { return nil }
        engine = e
    }

    deinit { mitsukey_engine_close(engine) }

    private func take(_ p: UnsafeMutablePointer<CChar>?) -> Any? {
        guard let p else { return nil }
        defer { mitsukey_engine_free_string(p) }
        do { return try JSONSerialization.jsonObject(with: Data(bytes: p, count: strlen(p))) } catch {
            log.error("変換エンジンの応答を解釈できません")
            return nil
        }
    }

    /// value は [[表記, 開始, 終了], …]
    private func words(_ value: Any?, of input: [Character]) -> [(surface: String, input: String)] {
        (value as? [[Any]] ?? []).compactMap { w in
            guard w.count == 3, let s = w[0] as? String, let a = w[1] as? Int, let b = w[2] as? Int, a < b,
                b <= input.count
            else { return nil }
            return (s, String(input[a..<b]))
        }
    }

    /// スコアの高い順で、末尾に kind のある候補が続く
    func convert(_ reading: String, left: String) -> [Candidate] {
        let input = Array(reading)
        return (take(mitsukey_engine_convert(engine, left, reading, false, 5)) as? [[String: Any]] ?? []).map { row in
            Candidate(
                words: words(row["words"], of: input).map { Word($0.surface, $0.input) },
                score: row["score"] as? Double ?? 0, kind: (row["kind"] as? String).flatMap(Candidate.Kind.init))
        }
    }

    /// スコアがほぼ同じ場合に、入力のたびに読みが入れ替わるのを防ぐための加点
    private static let currentReadingBonus = 0.5

    /// sonna の「そんあ」と「そんな」のように読みが複数ある場合は、スコアの高いほうを選ぶ
    func convert(_ reading: String, others: [String], left: String) -> (
        reading: String, candidates: [Candidate], other: Candidate?
    ) {
        var all = [(reading: reading, candidates: convert(reading, left: left), score: 0.0)]
        all[0].score = (all[0].candidates.first?.score ?? -.infinity) + Self.currentReadingBonus
        for r in others {
            let c = convert(r, left: left)
            if let s = c.first?.score { all.append((r, c, s)) }
        }
        all.sort { $0.score > $1.score }
        return (all[0].reading, all[0].candidates, all.count > 1 ? all[1].candidates.first : nil)
    }

    /// others は同じキー入力の別の読み方（sonna に対する sonnna）
    func convertKeys(_ keys: String, others: [String] = [], left: String) -> (keys: String, words: [KeyWord]) {
        func run(_ k: String) -> (keys: String, words: [KeyWord], score: Double) {
            let row = (take(mitsukey_engine_convert(engine, left, k, true, 1)) as? [[String: Any]])?.first
            return (
                k, words(row?["words"], of: Array(k)).map { KeyWord($0.surface, keys: $0.input) },
                row?["score"] as? Double ?? -.infinity
            )
        }
        var best = run(keys)
        best.score += Self.currentReadingBonus
        for k in others {
            let r = run(k)
            if r.score > best.score { best = r }
        }
        return (best.keys, best.words)
    }

    func score(_ keys: String, left: String) -> Double {
        ((take(mitsukey_engine_convert(engine, left, keys, true, 1)) as? [[String: Any]])?.first?["score"] as? Double)
            ?? .nan
    }

    func list(_ reading: String, left: String) -> [Choice] {
        let input = Array(reading)
        return (take(mitsukey_engine_candidates(engine, left, reading, 60)) as? [[String: Any]] ?? []).compactMap {
            row in
            let w = words(row["words"], of: input).map { Word($0.surface, $0.input) }
            guard w.reading == reading else { return nil }
            var c = Choice(w)
            c.isUnlikely = row["likely"] as? Bool == false
            return c
        }
    }

    func learn(_ words: [Learned]) {
        var at = 0
        let rows: [[Any]] = words.map { w in
            defer { at += w.reading.count }
            return [w.surface, at, at + w.reading.count, w.isChosen]
        }
        guard at > 0, let data = try? JSONSerialization.data(withJSONObject: rows),
            let json = String(data: data, encoding: .utf8)
        else { return }
        _ = mitsukey_engine_learn(engine, words.map(\.reading).joined(), json)
    }

    /// uses が false なら学習済みの登録語も使わない（学習内容を変更したら true を返す）
    func setWords(_ words: [UserWord], uses: Bool) -> Bool {
        let rows: [[Any]] = words.map { [$0.reading, $0.surface, $0.isLive] }
        guard let data = try? JSONSerialization.data(withJSONObject: rows),
            let json = String(data: data, encoding: .utf8)
        else { return false }
        return mitsukey_engine_set_words(engine, json, uses)
    }

    func showEmoji(_ on: Bool) { mitsukey_engine_show_emoji(engine, on) }
    func loadLearning(_ directory: URL) { mitsukey_engine_load_learning(engine, directory.path) }
    func saveLearning(_ directory: URL) {
        if !mitsukey_engine_save_learning(engine, directory.path) { log.error("変換学習を保存できません") }
    }
    /// 復元に使うデータを返す（学習していなければ空）
    func forget(_ w: Word) -> String {
        guard let p = mitsukey_engine_forget(engine, w.reading, w.surface) else { return "" }
        defer { mitsukey_engine_free_string(p) }
        return String(cString: p)
    }
    func restore(_ rows: String) { _ = mitsukey_engine_restore(engine, rows) }
    func clearLearning() { mitsukey_engine_clear_learning(engine) }
}
