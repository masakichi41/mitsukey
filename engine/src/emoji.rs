//! 変換後の語（祈る、桜）を Unicode CLDR の日本語キーワードと照合し、絵文字の候補を出す
use std::{collections::HashMap, sync::LazyLock};

/// 空文字列のキーには、絵文字全体の使用頻度順が入る
static BY_WORD: LazyLock<HashMap<&str, Vec<&str>>> =
    LazyLock::new(|| super::table(include_str!("../emoji.tsv")).map(|(w, e)| (w, e.split(' ').collect())).collect());
/// CLDR のキーワードに無い語の補足（キーは読み）
static EXTRA_BY_READING: LazyLock<HashMap<&str, Vec<&str>>> = LazyLock::new(|| {
    super::table(include_str!("../emoji-own.tsv"))
        .flat_map(|(r, e)| r.split(' ').map(move |r| (r, e.split(' ').collect())))
        .collect()
});
/// 送り仮名を除いた形（祈り → 祈）から引く
static STEMS: LazyLock<HashMap<&str, Vec<&str>>> = LazyLock::new(|| {
    let mut out: HashMap<&str, Vec<&str>> = HashMap::new();
    let mut words: Vec<_> = BY_WORD.iter().filter(|w| !w.0.is_empty()).collect();
    words.sort();
    for (w, e) in words {
        if let Some(s) = stem(w) {
            let all = out.entry(s).or_default();
            for x in e {
                if !all.contains(x) {
                    all.push(x);
                }
            }
        }
    }
    out
});
fn rank(e: &str) -> usize {
    BY_WORD.get("").and_then(|o| o.iter().position(|x| *x == e)).unwrap_or(999)
}

/// 送り仮名は2文字まで（3文字も含めると、「手がかり」の 🗝️ が「手をふる」に出る）
fn stem(word: &str) -> Option<&str> {
    let kana = |c: char| ('ぁ'..='ゖ').contains(&c);
    let s = word.trim_end_matches(kana);
    let is_kanji = |c: char| ('一'..='龥').contains(&c) || c == '々';
    (!s.is_empty() && s.chars().all(is_kanji) && word[s.len()..].chars().count() < 3 && !word.contains('を'))
        .then_some(s)
}

/// 「お願いします」を「お願い」で、「ごめん」を「ごめんなさい」で引くための語尾
const ENDINGS: [&str; 9] = ["ございます", "なさい", "します", "ます", "です", "する", "した", "さま", "さん"];

fn look(word: &str) -> Vec<&'static str> {
    let (exact, stems) = (BY_WORD.get(word), stem(word).filter(|s| *s != word).and_then(|s| STEMS.get(s)));
    if exact.is_some() || stems.is_some() {
        let mut out: Vec<&str> = exact.into_iter().chain(stems).flatten().copied().collect();
        if stems.is_some() {
            out.sort_by_key(|e| rank(e));
        }
        let mut seen = std::collections::HashSet::new();
        out.retain(|e| seen.insert(*e));
        return out;
    }
    let long = |s: &str| s.chars().count() > 1;
    ENDINGS
        .iter()
        .find_map(|e| {
            word.strip_suffix(e)
                .filter(|s| long(s))
                .and_then(|s| BY_WORD.get(s))
                .or_else(|| if long(word) { BY_WORD.get(format!("{word}{e}").as_str()) } else { None })
        })
        .cloned()
        .unwrap_or_default()
}

pub fn find(reading: &str, words: &[String]) -> Vec<String> {
    let mut out: Vec<&str> = EXTRA_BY_READING.get(reading).cloned().unwrap_or_default();
    let katakana: String = reading
        .chars()
        .map(|c| if ('ぁ'..='ゖ').contains(&c) { char::from_u32(c as u32 + 96).unwrap_or(c) } else { c })
        .collect();
    for w in [reading, katakana.as_str()].into_iter().chain(words.iter().map(String::as_str)) {
        let most = if out.is_empty() { 9 } else { 4 };
        for e in look(w).into_iter().take(most) {
            if !out.contains(&e) {
                out.push(e);
            }
        }
    }
    out.into_iter().map(String::from).collect()
}

/// ♡ や ☆ のように、文字として表示される記号は含まない
pub fn is_emoji(s: &str) -> bool {
    s.chars().any(|c| matches!(c, '\u{FE0F}' | '\u{1F000}'..='\u{1FAFF}' | '⌚' | '⌛' | '⏩'..='⏳' | '☔' | '☕' | '♈'..='♓' | '⚓' | '⚡' | '⚽' | '⚾' | '⛄' | '⛅' | '⛔' | '⛪' | '⛲' | '⛳' | '⛵' | '⛺' | '⛽' | '✅' | '✊' | '✋' | '✨' | '❌' | '❎' | '❓'..='❕' | '❗' | '⭐' | '⭕'))
}

/// 連続した記号の変換（！！ → ❗❗、‼️、!!）
pub fn runs(reading: &str) -> Vec<String> {
    let swap = |c: char| {
        Some(match c {
            '！' => ("❗", "!"),
            '？' => ("❓", "?"),
            '☆' | '★' => ("⭐", ""),
            '♡' | '♥' => ("❤️", ""),
            '♪' => ("🎵", ""),
            _ => return None,
        })
    };
    let Some(all) = reading.chars().map(swap).collect::<Option<Vec<_>>>().filter(|a| a.len() > 1) else {
        return vec![];
    };
    let one = match reading {
        "！！" => "‼️",
        "！？" | "？！" => "⁉️",
        "？？" => "⁇",
        _ => "",
    };
    [all.iter().map(|p| p.0).collect(), one.into(), all.iter().map(|p| p.1).collect::<String>()]
        .into_iter()
        .filter(|s| !s.is_empty())
        .collect()
}
