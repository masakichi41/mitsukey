//! つづりのまま入力した英単語の、大文字・小文字の選択と英語らしさの判定
//! Mitsume の一覧では Merge のような大文字が先になることがあるため、表の表記に合わせる
use mitsume_core::english::EnglishLexicon;
use std::collections::HashMap;
use std::path::Path;
use std::sync::LazyLock;

/// 小文字のつづり → (表での表記, 手動で選んだ語か)
static STYLES: LazyLock<HashMap<String, (Vec<String>, bool)>> = LazyLock::new(|| {
    let mut out: HashMap<String, (Vec<String>, bool)> = HashMap::new();
    for (table, chosen) in [(crate::english::CHOSEN, true), (crate::english::COMMON, false)] {
        for (word, readings) in
            crate::table(table).filter(|(w, _)| w.len() > 1 && w.chars().all(|c| c.is_ascii_alphabetic()))
        {
            let lower = word.to_lowercase();
            let (words, is_chosen) = out.entry(lower.clone()).or_insert_with(|| (vec![], chosen));
            // CHOSEN の表記を優先する
            if *is_chosen != chosen {
                continue;
            }
            // 読みの無い行は、一般の語にもなる名前（LINE と line）なので、どちらの表記も許す
            for w in std::iter::once(word.to_string()).chain(readings.is_empty().then_some(lower)) {
                if !words.contains(&w) {
                    words.push(w);
                }
            }
        }
    }
    out
});

/// 表に無ければ原形で引く（reviews → review、merged → merge）
fn styles(lower: &str) -> Option<&'static [String]> {
    let base = || ["s", "ed", "d", "ing"].iter().find_map(|end| STYLES.get(lower.strip_suffix(end)?));
    STYLES.get(lower).or_else(base).map(|s| s.0.as_slice())
}

/// 一般の語を大文字で始めた表記の減点（言語モデルは大文字のほうを高く評価しやすい）
const CAPITAL_PENALTY: f32 = 4.0;

pub fn bonus(surface: &str) -> f32 {
    if !surface.starts_with(|c: char| c.is_ascii_uppercase()) {
        return 0.0;
    }
    let lower = surface.to_lowercase();
    let is_plain = |words: &[String]| {
        !words.iter().any(|w| w == surface) && words.iter().any(|w| w.starts_with(|c: char| c.is_ascii_lowercase()))
    };
    if styles(&lower).is_some_and(is_plain) { -CAPITAL_PENALTY } else { 0.0 }
}

/// 手動で選んだ語の出現回数の下限（少ない語は Mitsume が候補から外す）
const MIN_COUNT: u64 = 1000;

/// Mitsume の english.dat に手動で選んだ語を足し、名前の表記は表のものだけにする
pub fn lexicon(path: &Path) -> Option<EnglishLexicon> {
    let text = std::fs::read_to_string(path).ok()?;
    let (head, rest) = text.split_once("#words\n")?;
    let (words, models) = rest.split_once("\n#")?;
    let mut left: HashMap<&str, &[String]> =
        STYLES.iter().filter(|(_, s)| s.1).map(|(w, s)| (w.as_str(), s.0.as_slice())).collect();
    let mut out = format!("{head}#words\n");
    for line in words.lines() {
        let mut f = line.split('\t');
        let (word, count) = (f.next()?, f.next()?);
        let own = left.remove(word).unwrap_or(&[]);
        let is_name = !own.is_empty() && !own.iter().any(|w| w == word);
        let surfaces: Vec<&str> =
            own.iter().map(String::as_str).chain(f.filter(|s| !is_name && !own.iter().any(|w| w == s))).collect();
        let count = count.parse::<u64>().ok()?.max(if own.is_empty() { 0 } else { MIN_COUNT });
        out += &format!("{word}\t{count}\t{}\n", surfaces.join("\t"));
    }
    for (word, own) in left {
        out += &format!("{word}\t{MIN_COUNT}\t{}\n", own.join("\t"));
    }
    EnglishLexicon::parse(&(out + "#" + models), path).ok()
}

/// 訓令式のままだと site（して）が英語と判定されるため、モデルに合わせてヘボン式に直す
fn hepburn(keys: &str) -> String {
    [("sy", "sh"), ("ty", "ch"), ("zy", "j"), ("si", "shi"), ("ti", "chi"), ("tu", "tsu"), ("zi", "ji")]
        .iter()
        .fold(keys.to_string(), |s, (a, b)| s.replace(a, b))
}

/// ローマ字より英語らしいほど高い（無いと、commitsuru が「黒光」に負ける）
pub fn typed_like(english: &EnglishLexicon, surface: &str) -> f32 {
    let keys = hepburn(&surface.to_lowercase());
    (english.typed_score(&keys).max(0.0) * keys.len() as f64) as f32
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ふつうの語は小文字_名前は表のとおり() {
        for w in ["Merge", "Review", "Meeting", "MUSIC", "Reviews", "Merged", "Testing"] {
            assert!(bonus(w) < 0.0, "{w}");
        }
        // 小文字、名前、略語、一般の語にもなる名前、表に無い語
        for w in ["merge", "GitHub", "Slack", "PDF", "LINE", "line", "Switch", "Bluetooth", "Cursor", "cursor"] {
            assert_eq!(bonus(w), 0.0, "{w}");
        }
    }

    #[test]
    fn 訓令式もヘボン式に直す() {
        for (a, b) in [("site", "shite"), ("tyotto", "chotto"), ("tukutta", "tsukutta"), ("commit", "commit")] {
            assert_eq!(hepburn(a), b);
        }
    }
}
