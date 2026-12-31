//! 途中の打鍵を見ていない状態（冷えた状態）から、前文つきで1回変換する時間を測る（アプリには含まれない）
//!
//! 使い方（先に scripts/build-engine.sh を実行しておく）:
//!     CARGO_TARGET_DIR=.build/engine cargo run --release --manifest-path engine/Cargo.toml \
//!         --example cold -- <モデルのフォルダ> <入力.tsv> <回数> <cpu|gpu> <cold|prefill|typing>
//!
//! - モデルのフォルダ: config.json のあるフォルダ（Models/nano）
//! - 入力: 1行に「id<TAB>前文<TAB>読み」
//! - cold: 毎回キャッシュを消し、前文から計算し直す
//! - prefill: 前文だけを先に計算しておく（その時間は含めない）
//! - typing: 前文つきで、100ms ごとに1かなずつ打ち進める
//! - 出力: 変換時間の中央値、95%、99%、最大（ms）と、280ms、500ms を超えた回数
use mitsume_ggml::{DeviceMode, GgmlRuntime, RuntimeOptions};
use std::time::{Duration, Instant};

/// アプリと同じ点数の付け方で変換する
#[allow(dead_code)]
#[path = "../src/lm.rs"]
mod lm;

extern "C" {
    fn pthread_set_qos_class_self_np(class: u32, relative: i32) -> i32;
}

fn main() -> Result<(), String> {
    unsafe { pthread_set_qos_class_self_np(0x21, 0) }; // 実アプリと同じ、入力用の優先度
    let a: Vec<String> = std::env::args().collect();
    let o =
        RuntimeOptions { device: if a[4] == "gpu" { DeviceMode::Gpu } else { DeviceMode::Cpu }, ..Default::default() };
    let mut rt = GgmlRuntime::open(std::path::Path::new(&a[1]), o)?;
    let text = std::fs::read_to_string(&a[2]).map_err(|e| e.to_string())?;
    let rows: Vec<Vec<&str>> = text.lines().map(|l| l.split('\t').collect()).collect();
    let (count, mut seed, mut ms) = (a[3].parse::<usize>().unwrap(), 12345u64, vec![]);
    lm::convert(&mut rt, "", "あいうえお", false, 1)?;
    let mut turn = 0u32;
    let begin = Instant::now();
    for i in 0..count {
        if a[5] == "typing" {
            break;
        }
        // 前文は、80〜120字になるまで近くの文をつなげる
        let mut left: Vec<char> = vec![];
        let mut j = i;
        while left.len() < 80 {
            left.splice(0..0, rows[j % rows.len()][1].chars());
            j += 1;
        }
        let left: String = left[left.len().saturating_sub(120)..].iter().collect();
        let reading: Vec<char> = rows[i % rows.len()][2].chars().collect();
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        let k = (5 + (seed >> 33) as usize % 30).min(reading.len());
        let reading: String = reading[..k].iter().collect();
        rt.clear_cache();
        if a[5] == "prefill" {
            rt.prefill_context(&left);
        }
        std::thread::sleep(Duration::from_millis(80));
        let t = Instant::now();
        lm::convert(&mut rt, &left, &reading, false, 5)?;
        ms.push(t.elapsed().as_secs_f64() * 1e3);
    }
    // typing: 前文つきで1かなずつ打ち進める(100msごと)
    let mut i = 0;
    while a[5] == "typing" && ms.len() < count {
        let reading: Vec<char> = rows[i % rows.len()][2].chars().collect();
        let left: String = {
            let c: Vec<char> = rows[i % rows.len()][1].chars().collect();
            c[c.len().saturating_sub(120)..].iter().collect()
        };
        i += 1;
        for k in 2..=reading.len().min(40) {
            if let Some(w) = (Duration::from_millis(100) * turn).checked_sub(begin.elapsed()) {
                std::thread::sleep(w);
            }
            turn += 1;
            let t = Instant::now();
            lm::convert(&mut rt, &left, &reading[..k].iter().collect::<String>(), false, 5)?;
            ms.push(t.elapsed().as_secs_f64() * 1e3);
        }
    }
    ms.sort_by(f64::total_cmp);
    let q = |p: f64| ms[((ms.len() - 1) as f64 * p) as usize];
    println!(
        "{}回 中央値 {:.0}  95% {:.0}  99% {:.0}  最大 {:.0} ms  280ms超え {}回  500ms超え {}回",
        ms.len(),
        q(0.5),
        q(0.95),
        q(0.99),
        q(1.0),
        ms.iter().filter(|x| **x > 280.0).count(),
        ms.iter().filter(|x| **x > 500.0).count()
    );
    Ok(())
}
