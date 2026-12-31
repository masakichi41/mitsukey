//! 文節の候補を、点数つきですべて出す（候補の並び順を評価するための道具で、アプリには含まれない）
//!
//! 使い方（先に scripts/build-engine.sh を実行しておく）:
//!     CARGO_TARGET_DIR=.build/engine cargo run --release --manifest-path engine/Cargo.toml \
//!         --example cands -- <モデルのフォルダ> <入力.tsv>
//!
//! - モデルのフォルダ: config.json のあるフォルダ（Models/nano）
//! - 入力: 1行に「id<TAB>左の文<TAB>読み」
//! - 出力: 1行に「id<TAB>文節の候補<TAB>文全体の候補」
//!   - 候補は \x1f で区切る
//!   - 文節の候補は「表記/点数/部分/記号」（部分と記号は 0 か 1）、文全体の候補は「表記/点数」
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
        let (whole, mut conv) = lm::convert(&mut rt, f[1], f[2], false, 20)?;
        let n = conv.split(0).map_err(|e| e.to_string())?.len();
        let list = if n == 0 {
            vec![]
        } else {
            rt.engine.span_candidates(&mut conv, 0, n - 1, 0).map_err(|e| e.to_string())?
        };
        let c: Vec<String> =
            list.iter().map(|c| format!("{}/{:.3}/{}/{}", c.text, c.score, c.partial as u8, c.sign as u8)).collect();
        let w: Vec<String> = whole.iter().map(|c| format!("{}/{:.3}", c.text, c.score)).collect();
        writeln!(out, "{}\t{}\t{}", f[0], c.join("\u{1f}"), w.join("\u{1f}")).unwrap();
    }
    Ok(())
}
