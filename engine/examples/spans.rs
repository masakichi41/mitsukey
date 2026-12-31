//! 文全体の変換を保ったまま、正解の文節ごとに候補を出す(前後の文脈を使う)。並び順の評価用。
//! 引数: モデル 入力TSV(id,前文,文節の読みを|でつないだもの)  出力: id@番号<TAB>候補(表記/点数/部分/記号)<TAB>文全体の上位5つのその範囲
use mitsume_ggml::{DeviceMode, GgmlRuntime, RuntimeOptions};
use std::io::Write;

/// アプリと同じ点数の付け方で変換する
#[allow(dead_code)]
#[path = "../src/lm.rs"]
mod lm;

fn main() -> Result<(), String> {
    let a: Vec<String> = std::env::args().collect();
    let mut o = RuntimeOptions::default();
    o.device = DeviceMode::Cpu;
    o.n_threads = 1;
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
