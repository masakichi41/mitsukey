import Foundation
import MitsukeyCore
import ZenzBackend

/// 読みの続きを予測する小さなモデル（GPU の混雑に影響されないよう CPU だけで動かす）
/// スレッドセーフではないため、1つのキューから呼ぶ
final class ReadingModel {
    private let api: azk_neural_api_v1
    private let model: OpaquePointer
    private let context: OpaquePointer
    private let vocabulary: Int
    private let isParticle: [Bool]
    private let endToken: Int
    /// kana が nil のトークンは文や節の終わり
    private var pieces: [(token: Int, kana: Character?)] = []
    /// 計算済みのトークン列と、各トークンの直後の分布
    private var tokens: [Int32] = []
    private var stats: [(next: ReadingStats.Next, logits: [Float])] = []
    /// 読みより前のトークン数と、モデルに計算結果が残っているトークン数
    private var headCount = 0, kept = 0

    init?(path: String) {
        guard let api = azk_neural_backend_v1()?.pointee, let model = api.load_model(path, true) else { return nil }
        // 失敗するたびに Engine が読み込み直すため、モデルを解放しないとメモリが増え続ける
        guard let context = api.create_context(model, 2, false, true) else {
            api.free_model(model)
            return nil
        }
        self.api = api
        self.model = model
        self.context = context
        vocabulary = Int(api.vocab_size(model))
        var flags = [Bool](repeating: false, count: vocabulary)
        for c in "、。ヲガハニノデトモヘヤカ！？」" {
            let t = Self.tokenize(api, model, String(c), bos: false)
            if t.count == 1 { flags[Int(t[0])] = true }
        }
        isParticle = flags
        endToken = Int(Self.tokenize(api, model, "\u{EE01}", bos: false).first ?? 0)
        for c in (0x30A1...0x30F4).map({ Character(Unicode.Scalar($0)!) }) + "ー\u{EE01}、。！？" {
            let t = Self.tokenize(api, model, String(c), bos: false)
            if t.count == 1 {
                pieces.append((Int(t[0]), "\u{EE01}、。！？".contains(c) ? nil : Character(String(c).hiragana)))
            }
        }
    }

    deinit {
        api.free_context(context)
        api.free_model(model)
    }

    func stats(reading: String, context left: String) -> ReadingStats? {
        let head = Self.tokenize(api, model, (left.isEmpty ? "" : "\u{EE02}" + left) + "\u{EE00}", bos: true)
        let body = Self.tokenize(api, model, reading.katakana, bos: false)
        guard !head.isEmpty, body.count == reading.count, head.count + body.count < 480 else { return nil }
        let all = head + body
        let same = min(zip(tokens, all).prefix { $0 == $1 }.count, stats.count, kept)
        _ = api.remove_sequence(context, 0, Int32(same), -1)
        tokens = Array(tokens.prefix(same))
        stats = Array(stats.prefix(same))
        kept = same
        headCount = head.count
        guard same == all.count || compute(Array(all[same...])) else { return nil }
        let h = head.count
        return ReadingStats(
            next: (0..<body.count).map { stats[h + $0].next },
            logp: (0..<body.count).map { Double(stats[h + $0 - 1].logits[Int(body[$0])]) }
        )
    }

    private func compute(_ rest: [Int32]) -> Bool {
        guard api.decode(context, rest, Int32(rest.count), Int32(tokens.count), 0, 0) == 0,
            let logits = api.logits(context)
        else {
            tokens = []
            stats = []
            kept = 0
            return false
        }
        for i in rest.indices {
            let row = Array(UnsafeBufferPointer(start: logits + i * vocabulary, count: vocabulary))
            stats.append(summarize(row))
        }
        tokens += rest
        kept = tokens.count
        return true
    }

    /// 文や節が終わる確率のほうが高ければ nil
    /// isTyped では、「し」の入力後に「しょ」にはならないため小書き文字を除く
    func likeliest(isTyped: Bool) -> (token: Int, kana: Character, logp: Double)? {
        guard let p = stats.last?.logits else { return nil }
        let small = isTyped ? pieces.filter { $0.kana.map(Self.small.contains) ?? false }.map(\.token) : []
        guard let best = pieces.filter({ !small.contains($0.token) }).max(by: { p[$0.token] < p[$1.token] }),
            let kana = best.kana
        else { return nil }
        return (
            best.token, kana, Double(p[best.token]) - log(max(1e-9, 1 - small.reduce(0) { $0 + exp(Double(p[$1])) }))
        )
    }
    static let small = Set("ぁぃぅぇぉゃゅょゎ")

    func extend(_ token: Int) -> Bool { tokens.count < 480 && compute([Int32(token)]) }

    /// 直前の stats の読みで、start 文字目以降を tail に置き換えた場合の1文字ごとの対数確率
    /// 計算を再利用できるよう、start の大きい順に呼ぶ
    func logp(from start: Int, tail: String) -> [Double]? {
        let t = Self.tokenize(api, model, tail.katakana, bos: false)
        let keep = headCount + start
        guard t.count == tail.count, let first = t.first, keep >= 1, keep <= stats.count, keep + t.count < 480 else {
            return nil
        }
        var out = [Double(stats[keep - 1].logits[Int(first)])]
        guard t.count > 1 else { return out }
        _ = api.remove_sequence(context, 0, Int32(min(kept, keep)), -1)
        // 元の読みの計算結果が消えている場合は計算し直す
        if kept < keep, api.decode(context, Array(tokens[kept..<keep]), Int32(keep - kept), Int32(kept), 0, 0) != 0 {
            kept = 0
            return nil
        }
        kept = keep
        guard api.decode(context, Array(t.dropLast()), Int32(t.count - 1), Int32(keep), 0, 0) == 0,
            let logits = api.logits(context)
        else {
            kept = 0
            return nil
        }
        for i in 1..<t.count {
            let row = UnsafeBufferPointer(start: logits + (i - 1) * vocabulary, count: vocabulary)
            let top = row.max()!
            out.append(Double(row[Int(t[i])] - top) - log(row.reduce(0.0) { $0 + exp(Double($1 - top)) }))
        }
        return out
    }

    private func summarize(_ row: [Float]) -> (ReadingStats.Next, [Float]) {
        let top = row.max()!
        var sum = 0.0
        for v in row { sum += exp(Double(v - top)) }
        let z = Double(top) + log(sum)
        var logp = [Float](repeating: 0, count: row.count)
        var entropy = 0.0
        var particle = 0.0
        for (i, v) in row.enumerated() {
            let l = Double(v) - z
            let p = exp(l)
            logp[i] = Float(l)
            entropy -= p * l
            if isParticle[i] { particle += p }
        }
        return (.init(end: Double(logp[endToken]), particle: particle, entropy: entropy, best: Double(top) - z), logp)
    }

    private static func tokenize(_ api: azk_neural_api_v1, _ model: OpaquePointer, _ s: String, bos: Bool) -> [Int32] {
        var out = [Int32](repeating: 0, count: s.utf8.count + 4)
        let n = api.tokenize(model, s, Int32(s.utf8.count), &out, Int32(out.count), bos)
        return Array(out.prefix(Int(max(0, n))))
    }

}
