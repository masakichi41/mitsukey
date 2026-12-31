//! 文全体の変換を保ったまま、正解の文節ごとに候補を出す（前後の文脈を使う）
//! 候補の並び順を評価するための道具で、アプリには含まれない
//!
//! 使い方（先に scripts/build-engine.sh を実行しておく）:
//!     CARGO_TARGET_DIR=.build/engine cargo run --release --manifest-path engine/Cargo.toml \
//!         --example spans -- <モデルのフォルダ> <入力.tsv>
//!
//! - モデルのフォルダ: config.json のあるフォルダ（Models/nano）
//! - 入力: 1行に「id<TAB>前文<TAB>文節の読みを | でつないだもの」
//! - 出力: 文節ごとに1行「id@番号<TAB>文節の候補<TAB>文全体の上位5つの、その範囲の表記」
//!   - 候補は \x1f で区切る
//!   - 文節の候補は「表記/点数/部分/記号」（部分と記号は 0 か 1）、文全体のほうは「表記/0」
//!   - 文節の境界が変換結果と合わなければ、候補は空になる
use mitsume_ggml::{DeviceMode, GgmlRuntime, RuntimeOptions};
use std::io::Write;

/// アプリと同じ点数の付け方で変換する
#[allow(dead_code)]
#[path = "../src/lm.rs"]
mod lm;

fn main() -> Result<(), String> {
    let a: Vec<String> = std::env::args().collect();
    let o = RuntimeOptions { device: DeviceMode::Cpu, n_threads: 1, ..Default::default() };
    let mut rt = GgmlRuntime::open(std::path::Path::new(&a[1]), o)?;
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for l in std::fs::read_to_string(&a[2]).map_err(|e| e.to_string())?.lines() {
        let f: Vec<&str> = l.split('\t').collect();
        let parts: Vec<&str> = f[2].split('|').collect();
        let (_, mut conv) = lm::convert(&mut rt, f[1], &parts.concat(), false, 5)?;
        let whole: Vec<Vec<(usize, usize, String)>> = (0..conv.candidates().len())
            .map(|i| {
                conv.candidate_segments(i).unwrap().iter().map(|s| (s.start, s.end, conv.text(&s.edges))).collect()
            })
            .collect();
        let mut at = 0;
        for (i, p) in parts.iter().enumerate() {
            let (s, e) = (at, at + p.chars().count());
            at = e;
            let segs = conv.split(0).map_err(|e| e.to_string())?.to_vec();
            let (first, last) = (segs.iter().position(|x| x.start == s), segs.iter().position(|x| x.end == e));
            let (Some(first), Some(last)) = (first, last) else {
                writeln!(out, "{}@{}\t\t", f[0], i).unwrap();
                continue;
            };
            let list = rt.engine.span_candidates(&mut conv, first, last, 0).map_err(|e| e.to_string())?;
            let c: Vec<String> = list
                .iter()
                .map(|c| format!("{}/{:.3}/{}/{}", c.text, c.score, c.partial as u8, c.sign as u8))
                .collect();
            let mut w: Vec<String> = vec![];
            for path in &whole {
                let inside: Vec<_> = path.iter().filter(|x| x.0 >= s && x.1 <= e).collect();
                if inside.first().map(|x| x.0) == Some(s) && inside.last().map(|x| x.1) == Some(e) {
                    let t: String = inside.iter().map(|x| x.2.as_str()).collect();
                    if !w.contains(&t) {
                        w.push(t);
                    }
                }
            }
            writeln!(
                out,
                "{}@{}\t{}\t{}",
                f[0],
                i,
                c.join("\u{1f}"),
                w.iter().map(|t| format!("{t}/0")).collect::<Vec<_>>().join("\u{1f}")
            )
            .unwrap();
        }
    }
    Ok(())
}
