//! 候補の一覧（mitsukey_engine_candidates）の内容と並び順
use crate::rows::{Words, edge_surfaces, spelled, with_english};
use crate::{Engine, SYMBOLS, converted, emoji, is_symbols, kana, lm, penalty};
use mitsume_core::engine::Candidate;
use mitsume_core::features::UNK;
use serde_json::{Value, json};

const ODD_PENALTY: f32 = 10.0;

/// 戻り値: [{words: [[表記, 開始, 終了]...], likely}...]
/// 並び順は、選び直した表記、候補にだけ出す登録語、文としての変換結果、その他（点数順）
pub fn list(rt: &mut Engine, context: &str, reading: &str, limit: u32) -> Result<Value, String> {
    let length = reading.chars().count();
    let (mut list, mut conv) = converted(rt, context, reading, false, 5)?;
    let own = rt.listed.get(reading).cloned().unwrap_or_default();
    if list.is_empty() {
        return Ok(own.iter().map(|s| json!({"words": [(s, 0, length)], "likely": true})).collect());
    }
    let shown = spelled(&conv, &list[0], length);
    // 学習の加点で、ほかの候補（「箸を」の後の「橋を」）が一覧から消えるため、学習なしで集める
    // 2番目が学習前の1番目になり、1回の選び直しで元に戻せる
    if rt.learned().knows(reading) {
        (list, conv) = rt.unlearned(|rt| converted(rt, context, reading, false, 5))?;
    }
    let first = list[0].text.clone();
    let n = conv.split(0).map_err(|e| e.to_string())?.len();
    let mut more = rt.engine.span_candidates(&mut conv, 0, n - 1, 0).map_err(|e| e.to_string())?;
    more.retain(|c| !c.partial && list.iter().all(|l| l.text != c.text));
    more.sort_by(|a, b| {
        kana::is_odd(&edge_surfaces(&conv, a))
            .cmp(&kana::is_odd(&edge_surfaces(&conv, b)))
            .then(b.score.total_cmp(&a.score))
    });
    // この点数は言語モデルを含まず、旧字体や当て字が上に来るため、上位6件を採点し直す
    let rest = more.split_off(more.len().min(6));
    list.append(&mut more);
    let texts: Vec<&str> = list.iter().map(|c| c.text.as_str()).collect();
    let lm = lm::scores(rt, context, &texts)?;
    let weight = rt.opts.exact_pruner_weight.or(rt.opts.pruner_weight).unwrap_or(0.45);
    let best = conv.candidates().first().map_or(vec![], |c| c.path.clone());
    // (点数, 学習や登録の加点を除いた点数)
    // likely を加点込みで決めると、選ぶたびにほかの候補がサジェストウィンドウから消えていく
    let mut list: Vec<(f32, f32, Candidate)> = lm
        .into_iter()
        .zip(list)
        .map(|(lm, c)| {
            let lattice = if c.path.is_empty() { c.score } else { rt.engine.crf_path_score(&conv, &c.path) };
            // 言語モデルの語彙に無い文字は点数が信頼できないため、後ろに回す
            let unknown = if c.text.chars().any(|x| rt.engine.vocab().id(x) == UNK) { 20.0 } else { 0.0 };
            let bonus = rt.engine.path_preserved_bonus(&conv, &c.path);
            let score = lm + weight * lattice + (1.0 - weight) * bonus - penalty(&c, &conv, length) - unknown;
            // 1番目と同じ英数字に付く12点は幅の設定によるもので、学習の加点ではない
            let widths = c
                .path
                .iter()
                .filter(|e| best.contains(e) && conv.text(&[**e]).chars().any(|x| x.is_ascii_alphanumeric()))
                .count();
            // 学習の加点は、lattice にはそのまま、bonus には 0.65 倍で含まれる
            let learned = (bonus - 12.0 * widths as f32) * (weight / 0.65 + 1.0 - weight);
            (score, score - learned, c)
        })
        .collect();
    // 送り仮名を落とした漢字（遊ぶ → 遊）は人名の読みなので、後ろに回す
    list.iter_mut().filter(|c| drops_ending(&first, &c.2.text)).for_each(|c| {
        c.0 -= 5.0;
        c.1 -= 5.0;
    });
    for c in list.iter_mut().filter(|c| c.2.text != first) {
        let words = edge_surfaces(&conv, &c.2);
        if leaves_first_kana(&words) || kana::is_odd(&words) {
            c.0 -= ODD_PENALTY;
            c.1 -= ODD_PENALTY;
        }
    }
    list.sort_by(|a, b| (b.2.text == first).cmp(&(a.2.text == first)).then(b.0.total_cmp(&a.0)));
    // これより離れた候補は、ほとんど選ばれない
    let least = list.iter().map(|c| c.1).fold(f32::MIN, f32::max) - 5.0;
    list.extend(rest.into_iter().map(|c| (f32::MIN, f32::MIN, c)));

    let picked = rt.learned().picked(reading);
    let mut rows: Vec<(Words, bool)> =
        list.iter().map(|(_, natural, c)| (spelled(&conv, c, length), *natural >= least)).collect();
    rows = with_english(rows, reading);
    if let Some(symbols) = SYMBOLS.get(reading) {
        // 記号の名前（やじるし）は4つまで likely にし、短い読み（うえ、ご）は一覧にだけ出す
        let alone = is_symbols(reading);
        let at = if alone { 1 } else { rows.iter().take_while(|r| r.1).count() };
        rows.splice(
            at..at,
            symbols.iter().enumerate().map(|(i, s)| (vec![(s.to_string(), 0, length)], alone || length >= 3 && i < 4)),
        );
    }
    rows.splice(
        rows.len().min(1)..rows.len().min(1),
        emoji::runs(reading).into_iter().map(|s| (vec![(s, 0, length)], true)),
    );
    rows.splice(
        0..0,
        picked.into_iter().chain(own).map(|s| vec![(s, 0, length)]).chain([shown]).map(|words| (words, true)),
    );
    let surface = |r: &(Words, bool)| r.0.iter().map(|w| w.0.as_str()).collect::<String>();
    let mut seen = std::collections::HashSet::new();
    rows.retain(|r| seen.insert(surface(r)));
    // 異体字セレクタ（U+FE0F）の有無だけが違う候補（❤ と ❤️）は、1つにまとめる
    rows.retain(|r| {
        let s = surface(r);
        match s.strip_suffix('\u{FE0F}') {
            Some(t) => !(emoji::is_emoji(t) && seen.contains(t)),
            None => emoji::is_emoji(&s) || !seen.contains(&(s + "\u{FE0F}")),
        }
    });
    if !rt.shows_emoji {
        // 登録語の絵文字は残す
        rows.retain(|r| {
            r.0.iter().all(|w| {
                !emoji::is_emoji(&w.0)
                    || rt.words.contains(&(reading.chars().take(w.2).skip(w.1).collect(), w.0.clone()))
            })
        });
    } else if !is_symbols(reading) {
        // 一覧の1ページ目に入るよう、3つまでは likely の直後に、残りは末尾に置く
        // 以前に選んだ絵文字は2番目に出す
        let words: Vec<String> = rows.iter().take(3).map(surface).collect();
        let mut faces = emoji::find(reading, &words);
        let mut liked = rt.learned().faces(reading);
        for f in [&mut faces, &mut liked] {
            f.retain(|s| !rows.iter().any(|r| r.1 && surface(r) == *s));
        }
        faces.retain(|s| !liked.contains(s));
        rows.retain(|r| !faces.contains(&surface(r)) && !liked.contains(&surface(r)));
        let at = rows.iter().take_while(|r| r.1).count().clamp(3, 6).min(rows.len());
        let row = |s: String| (vec![(s, 0, length)], false);
        let mut faces = faces.into_iter().map(row);
        rows.splice(at..at, faces.by_ref().take(3).collect::<Vec<_>>());
        rows.extend(faces);
        rows.splice(rows.len().min(1)..rows.len().min(1), liked.into_iter().map(row));
    }
    rows.truncate(limit as usize);
    Ok(rows.iter().map(|(words, likely)| json!({"words": words, "likely": likely})).collect())
}

/// 動詞の終止形から送り仮名を落とした漢字か（遊ぶ → 遊）
fn drops_ending(verb: &str, text: &str) -> bool {
    let kana = |c: char| ('ぁ'..='ゖ').contains(&c);
    verb.strip_prefix(text).is_some_and(|e| e.chars().all(kana) && e.ends_with(|c| "うくぐすつぬぶむる".contains(c)))
        && !text.ends_with(kana)
}

/// 先頭のかな1文字だけが変換されずに残っているか（き|館）
fn leaves_first_kana(words: &[String]) -> bool {
    // 「お話」「ご飯」「み仏」の接頭語は除く
    let [first, second, ..] = words else { return false };
    let mut c = first.chars();
    matches!((c.next(), c.next()), (Some('ぁ'..='ゖ'), None))
        && !"おごみ".contains(first.as_str())
        && second.starts_with(|c| ('一'..='龥').contains(&c))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 送り仮名を落とした字を見分ける() {
        assert!(drops_ending("遊ぶ", "遊") && drops_ending("公園で遊ぶ", "公園で遊"));
        for (a, b) in [
            ("話し", "話"),
            ("思い", "思"),
            ("遊ぶ", "遊ぶ"),
            ("データベース", "データ"),
            ("今日は", "今日"),
            ("遊ぶ", ""),
        ] {
            assert!(!drops_ending(a, b), "{a} {b}");
        }
    }

    #[test]
    fn 頭のかなだけが残った候補を見分ける() {
        let check = |w: &[&str]| leaves_first_kana(&w.iter().map(|s| s.to_string()).collect::<Vec<_>>());
        assert!(check(&["き", "館"]) && check(&["き", "感", "が"]));
        for w in [&["お", "話"][..], &["聞か", "ん"], &["機関"], &["か弱い"], &["え", "、", "本当"], &["し", "て"]]
        {
            assert!(!check(w), "{w:?}");
        }
    }
}
