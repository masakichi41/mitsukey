//! カタカナの読みから、候補に出す英語のつづりを引く（データベース → database）
use std::collections::{HashMap, HashSet};

/// 手動で選んだ開発用語（COMMON より優先）
pub const CHOSEN: &str = include_str!("../english.tsv");
pub const COMMON: &str = include_str!("../english-common.tsv");
const MAX_SPELLINGS: usize = 4;

pub struct English {
    exact: HashMap<String, Vec<&'static str>>,
    /// 表記揺れを吸収した読み → 元の読み
    loose: HashMap<String, Vec<String>>,
    chosen: HashSet<&'static str>,
}

pub fn hiragana(s: &str) -> String {
    s.chars().map(|c| if ('ァ'..='ヶ').contains(&c) { char::from_u32(c as u32 - 0x60).unwrap() } else { c }).collect()
}

/// 表記揺れの吸収（データーベース = データベース、ペイジ = ページ、ヴァ = バ）
fn loosened(reading: &str) -> String {
    let mut s = reading.to_string();
    for (a, b) in [
        ("ゔぁ", "ば"),
        ("ゔぃ", "び"),
        ("ゔぇ", "べ"),
        ("ゔぉ", "ぼ"),
        ("ゔ", "ぶ"),
        ("ふぁ", "ふあ"),
        ("ふぃ", "ふい"),
        ("ふぇ", "ふえ"),
        ("ふぉ", "ふお"),
        ("うぃ", "うい"),
        ("うぇ", "うえ"),
        ("うぉ", "うお"),
        ("てぃ", "て"),
        ("でぃ", "で"),
        ("ぢ", "じ"),
        ("づ", "ず"),
    ] {
        s = s.replace(a, b);
    }
    let mut out = String::new();
    for c in s.chars() {
        let last = out.chars().last().map_or(' ', vowel);
        // 「えい」「おう」は長音とみなす
        if c == 'ー' || (c == 'い' && last == 'e') || (c == 'う' && last == 'o') {
            continue;
        }
        out.push(c);
    }
    out
}

/// end point と endpoint を同じ語とみなす
fn plain(word: &str) -> impl Iterator<Item = char> + '_ {
    word.chars().filter(|c| !" -".contains(*c)).map(|c| c.to_ascii_lowercase())
}

fn vowel(c: char) -> char {
    if "えけせてねへめれげぜでべぺぇ".contains(c) {
        'e'
    } else if "おこそとのほもよろごぞどぼぽょぉ".contains(c) {
        'o'
    } else {
        ' '
    }
}

impl English {
    pub fn new() -> English {
        let chosen = CHOSEN.lines().filter_map(|l| Some(l.split_once('\t')?.0)).collect();
        let mut e = English { exact: HashMap::new(), loose: HashMap::new(), chosen };
        for (word, readings) in [CHOSEN, COMMON]
            .iter()
            .flat_map(|t| t.lines())
            .filter(|l| !l.starts_with('#'))
            .filter_map(|l| l.split_once('\t'))
            .filter(|(_, r)| !r.is_empty())
        {
            for r in readings.split(' ').map(hiragana) {
                let list = e.exact.entry(r.clone()).or_default();
                if list.is_empty() {
                    e.loose.entry(loosened(&r)).or_default().push(r);
                }
                if !list.iter().any(|w| plain(w).eq(plain(word))) {
                    list.push(word);
                }
            }
        }
        e
    }

    fn whole(&self, reading: &str) -> &[&'static str] {
        let near = || {
            let (key, n) = (loosened(reading), reading.chars().count());
            // 短い読みは、長音の有無で別の語になる（マジ、マージ）
            let fits = |r: &&String| r.chars().count() == n || key.chars().count() > 2;
            self.exact.get(self.loose.get(&key)?.iter().find(fits)?)
        };
        self.exact.get(reading).or_else(near).map_or(&[], |v| v)
    }

    pub fn exactly(&self, reading: &str) -> Vec<String> {
        with_cases(self.exact.get(reading).map_or(&[], |v| v))
    }

    pub fn chosen(&self, reading: &str) -> Vec<String> {
        with_cases(&self.whole(reading).iter().copied().filter(|w| self.chosen.contains(w)).collect::<Vec<_>>())
    }

    /// 1語で見つからなければ2〜3語に分ける（バックエンドサーバー → backend server）
    pub fn spellings(&self, reading: &str) -> Vec<String> {
        let whole = self.whole(reading);
        if whole.is_empty() {
            self.joined(&reading.chars().collect::<Vec<_>>(), 3).into_iter().map(|w| w.join(" ")).collect()
        } else {
            with_cases(whole)
        }
    }

    /// 語数が最少の分け方を選び、同数なら前の語が長いほうを優先する
    fn joined(&self, reading: &[char], most: usize) -> Option<Vec<&'static str>> {
        if let Some(w) = self.exact.get(&reading.iter().collect::<String>()) {
            return Some(vec![w[0]]);
        }
        if most < 2 {
            return None;
        }
        let mut best: Option<Vec<&'static str>> = None;
        for at in
            (2..reading.len().saturating_sub(1)).rev().filter(|&at| !"ーっんぁぃぅぇぉゃゅょ".contains(reading[at]))
        {
            let Some(head) = self.exact.get(&reading[..at].iter().collect::<String>()) else { continue };
            let room = best.as_ref().map_or(most, |b| b.len() - 1);
            if room < 2 {
                break;
            }
            if let Some(rest) = self.joined(&reading[at..], room - 1) {
                best = Some([vec![head[0]], rest].concat());
            }
        }
        best
    }
}

/// commit → commit, Commit / Notion → Notion, notion
fn with_cases(words: &[&str]) -> Vec<String> {
    let mut out: Vec<String> = words.iter().take(MAX_SPELLINGS).map(|w| w.to_string()).collect();
    for w in words.iter().take(MAX_SPELLINGS) {
        let other = if w.chars().any(char::is_uppercase) { w.to_lowercase() } else { w[..1].to_uppercase() + &w[1..] };
        if !out.contains(&other) {
            out.push(other);
        }
    }
    out.truncate(MAX_SPELLINGS);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 読みからつづりを引く() {
        let e = English::new();
        let first = |r: &str| e.spellings(&hiragana(r)).into_iter().next().unwrap_or_default();
        for (reading, word) in [
            ("コンティニュー", "continue"),
            ("ジェミニ", "Gemini"),
            ("リポジトリ", "repository"),
            ("レポジトリ", "repository"),
            ("プルリクエスト", "pull request"),
            ("クロードコード", "Claude Code"),
            ("ジャヴァスクリプト", "JavaScript"),
            // 表に無い表記揺れと、2語の連結
            ("データーーベース", "database"),
            ("アプロプリエエト", ""),
            ("アップデイト", "update"),
            ("バックエンドサーバー", "backend server"),
            ("マージ", "merge"),
            // 「マジ」から merge を出さない
            ("マジ", ""),
        ] {
            assert_eq!(first(reading), word, "{reading}");
        }
        assert_eq!(e.spellings("こみっと"), ["commit", "Commit"]);
        assert_eq!(e.spellings("のーしょん"), ["Notion", "notion"]);
    }
}
