//! 言語モデルの呼び出しをラップし、Mitsume を書き換えずに採点方法を変える
use mitsume_core::engine::{Candidate, Conversion};
use mitsume_core::features::{EOS, PAD, Vocab};
use mitsume_core::{
    ExactForwardPlan, ExactReversePlan, ForwardDagPlan, LmBackend, ReverseDagPlan, ThreeTierConfig, romaji,
    run_three_tier,
};
use mitsume_ggml::{GgmlRuntime, LmHolder};

/// 入力途中の読みは文末とは限らないため、句読点や助詞が続く確率も合わせて採点する
/// 文末だけで採点すると、「ひと」が「ヒト」、「あした」が「芦田」になる
const BOUNDARY: &str = "。、！？」）…はがをにのでともへやか";
/// 語の途中の可能性もあるため、1 より小さくする
const BOUNDARY_WEIGHT: f32 = 0.5;

fn boundary_score(logprobs: impl Iterator<Item = f32>) -> f32 {
    BOUNDARY_WEIGHT * logprobs.map(f32::exp).sum::<f32>().max(f32::MIN_POSITIVE).ln()
}

/// 文末（EOS）の確率を、区切りの文字の確率も合わせた値に置き換える
struct Boundary<'a, L> {
    lm: &'a mut L,
    /// 区切りのトークン（先頭は EOS）
    ends: Vec<i32>,
    /// eval_exact_forward の後にモデルに残る前文と、そのトークン数
    held: Option<(String, usize)>,
}

impl<'a, L> Boundary<'a, L> {
    fn new(lm: &'a mut L, vocab: &Vocab) -> Self {
        Boundary {
            lm,
            ends: std::iter::once(EOS).chain(vocab.encode(BOUNDARY)).map(|t| t as i32).collect(),
            held: None,
        }
    }
}

impl<L: LmBackend> LmBackend for Boundary<'_, L> {
    fn max_context(&self) -> usize {
        self.lm.max_context()
    }
    fn rev_max_context(&self) -> usize {
        self.lm.rev_max_context()
    }
    fn rev_bos(&self) -> i32 {
        self.lm.rev_bos()
    }
    fn has_reverse(&self) -> bool {
        self.lm.has_reverse()
    }
    fn eval_dag_reverse(&mut self, plan: &ReverseDagPlan) -> Result<Vec<f32>, String> {
        self.lm.eval_dag_reverse(plan)
    }
    fn eval_exact_reverse(&mut self, plan: &ExactReversePlan) -> Result<(Vec<f32>, Vec<f32>), String> {
        self.lm.eval_exact_reverse(plan)
    }

    fn eval_dag_forward(&mut self, plan: &ForwardDagPlan) -> Result<Vec<f32>, String> {
        let at: Vec<usize> = (0..plan.q_toks.len()).filter(|&i| plan.q_toks[i] == EOS as i32).collect();
        let mut wide = plan.clone();
        for (&i, &t) in at.iter().flat_map(|i| self.ends[1..].iter().map(move |t| (i, t))) {
            wide.q_rows.push(plan.q_rows[i]);
            wide.q_toks.push(t);
        }
        let mut out = self.lm.eval_dag_forward(&wide)?;
        let more = out.split_off(plan.q_toks.len());
        for (&i, m) in at.iter().zip(more.chunks(self.ends.len() - 1)) {
            out[i] = boundary_score(std::iter::once(out[i]).chain(m.iter().copied()));
        }
        Ok(out)
    }

    /// 候補ごとに、そのままの行と、区切りのトークンを1つずつ足した行を作る
    fn eval_exact_forward(&mut self, plan: &ExactForwardPlan) -> Result<Vec<f32>, String> {
        let (w, rows) = (plan.max_c, self.ends.len() + 1);
        let mut wide = ExactForwardPlan {
            n_cands: plan.n_cands * rows,
            targets: vec![PAD as i32; plan.n_cands * rows * w],
            keep: vec![0.0; plan.n_cands * rows * w],
            ..plan.clone()
        };
        for (r, end) in (0..plan.n_cands)
            .flat_map(|c| std::iter::once(None).chain(self.ends.iter().copied().map(Some)).map(move |e| (c, e)))
            .enumerate()
        {
            let (c, end) = end;
            // 元の行の末尾にある EOS を除く
            let n = plan.keep[c * w..(c + 1) * w].iter().filter(|k| **k > 0.0).count() - 1;
            for (t, token) in plan.targets[c * w..c * w + n].iter().copied().chain(end).enumerate() {
                wide.targets[r * w + t] = token;
                wide.keep[r * w + t] = 1.0;
            }
        }
        let sums = self.lm.eval_exact_forward(&wide)?;
        self.held = Some((plan.ctx_slice.clone(), plan.prefix_ids.len()));
        Ok(sums.chunks(rows).map(|s| s[0] + boundary_score(s[1..].iter().map(|v| v - s[0]))).collect())
    }
}

/// input は、keys が true ならローマ字のキー入力、false ならかなの読み
pub fn convert(
    rt: &mut GgmlRuntime,
    context: &str,
    input: &str,
    keys: bool,
    limit: usize,
) -> Result<(Vec<Candidate>, Conversion), String> {
    let mut conv = if keys {
        rt.engine.open_keys(context, input, &romaji::compose(&input.chars().collect::<Vec<_>>()), limit)
    } else {
        rt.engine.open(context, input, limit)
    }
    .map_err(|e| e.to_string())?;
    if matches!(rt.lm, LmHolder::None) || conv.candidates().is_empty() {
        return Ok((conv.candidates().to_vec(), conv));
    }
    let (o, d) = (&rt.opts, ThreeTierConfig::default());
    let config = ThreeTierConfig {
        rw: o.rw.unwrap_or(d.rw),
        rc: o.rc.unwrap_or(d.rc),
        pruner_weight: o.pruner_weight.unwrap_or(d.pruner_weight),
        rev_gate: o.rev_gate.unwrap_or(d.rev_gate),
        verify_gate: o.verify_gate,
        prior_weight: o.prior_weight,
        exact_pruner_weight: o.exact_pruner_weight,
        finalist_gap: o.finalist_gap,
        max_finalists: 5,
    };
    let mut lm = Boundary::new(&mut rt.lm, rt.engine.vocab());
    let out = run_three_tier(&rt.engine, &mut conv, context, limit, config, &mut rt.lm_cache, &mut lm)
        .map_err(|e| e.to_string());
    let held = lm.held;
    keep(rt, &out, held);
    Ok((out?.candidates, conv))
}

/// 候補ごとの採点でモデルに残る前文が変わるため、キャッシュの記録も更新する
/// 食い違うと、次の変換で異常終了する
fn keep<T>(rt: &mut GgmlRuntime, result: &Result<T, String>, held: Option<(String, usize)>) {
    match (result, held) {
        (Err(_), _) => rt.clear_cache(),
        (_, Some((context, length))) => rt.lm_cache.mark_prefix_cached(context, length),
        _ => {}
    }
}

/// context に続く文としての対数確率
pub fn scores(rt: &mut GgmlRuntime, context: &str, texts: &[&str]) -> Result<Vec<f32>, String> {
    let plan = ExactForwardPlan::build(rt.engine.vocab(), context, rt.lm.max_context(), texts);
    let out = Boundary::new(&mut rt.lm, rt.engine.vocab()).eval_exact_forward(&plan);
    keep(rt, &out, Some((plan.ctx_slice, plan.prefix_ids.len())));
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 文字ごとに固定の確率を返す、モックの言語モデル
    struct Fixed;
    fn value(token: i32) -> f32 {
        -(token as f32) / 7.0
    }

    impl LmBackend for Fixed {
        fn max_context(&self) -> usize {
            40
        }
        fn rev_max_context(&self) -> usize {
            0
        }
        fn rev_bos(&self) -> i32 {
            0
        }
        fn has_reverse(&self) -> bool {
            false
        }
        fn eval_dag_forward(&mut self, plan: &ForwardDagPlan) -> Result<Vec<f32>, String> {
            Ok(plan.q_toks.iter().map(|&t| value(t)).collect())
        }
        fn eval_dag_reverse(&mut self, _: &ReverseDagPlan) -> Result<Vec<f32>, String> {
            Err("使わない".into())
        }
        fn eval_exact_forward(&mut self, plan: &ExactForwardPlan) -> Result<Vec<f32>, String> {
            Ok((0..plan.n_cands)
                .map(|r| {
                    (0..plan.max_c).map(|t| r * plan.max_c + t).map(|i| plan.keep[i] * value(plan.targets[i])).sum()
                })
                .collect())
        }
        fn eval_exact_reverse(&mut self, _: &ExactReversePlan) -> Result<(Vec<f32>, Vec<f32>), String> {
            Err("使わない".into())
        }
    }

    #[test]
    fn 候補の点数に_区切りの見込みが1回だけ入る() {
        let path = std::env::temp_dir().join(format!("mitsukey-vocab-{}.json", std::process::id()));
        std::fs::write(
            &path,
            serde_json::to_string(&("会議人".to_owned() + BOUNDARY).chars().map(String::from).collect::<Vec<_>>())
                .unwrap(),
        )
        .unwrap();
        let vocab = Vocab::load(&path).unwrap();
        std::fs::remove_file(&path).unwrap();
        let end =
            0.5 * std::iter::once(EOS).chain(vocab.encode(BOUNDARY)).map(|t| value(t as i32).exp()).sum::<f32>().ln();
        let plan = ExactForwardPlan::build(&vocab, "人", 40, &["会議", "人"]);
        let (mut fixed, texts) = (Fixed, ["会議", "人"]);
        let mut lm = Boundary::new(&mut fixed, &vocab);
        for (got, text) in lm.eval_exact_forward(&plan).unwrap().iter().zip(texts) {
            let want = vocab.encode(text).map(|t| value(t as i32)).sum::<f32>() + end;
            assert!((got - want).abs() < 1e-4, "{text}: {got} {want}");
        }
        assert_eq!(lm.held.unwrap().0, plan.ctx_slice);
    }
}
