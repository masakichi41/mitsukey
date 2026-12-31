//! 候補の語の並び（表記と読みの範囲）と、その中のカタカナ語を英語に替えた候補
use crate::{ENGLISH, kana};
use mitsume_core::engine::{Candidate, Conversion};

/// (表記, 開始, 終了) の並び（位置は読みの先頭から数えた文字数）
pub type Words = Vec<(String, usize, usize)>;

/// 辞書の語ごとに分けた表記
pub fn edge_surfaces(conv: &Conversion, c: &Candidate) -> Vec<String> {
    if c.path.is_empty() {
        return vec![c.text.clone()];
    }
    conv.path_segments(&c.path).iter().flat_map(|s| &s.edges).map(|e| conv.text(&[*e])).collect()
}

pub fn spelled(conv: &Conversion, c: &Candidate, length: usize) -> Words {
    if c.path.is_empty() {
        return vec![(c.text.clone(), 0, length)];
    }
    conv.path_segments(&c.path).iter().map(|s| (conv.text(&s.edges), s.start, s.end)).collect()
}

fn is_katakana(c: char) -> bool {
    ('ァ'..='ヶ').contains(&c) || c == 'ー'
}

/// 「コミットし」のような語は、カタカナの部分だけを範囲に含める
pub fn katakana_runs(words: &Words) -> Vec<(usize, usize)> {
    let mut runs: Vec<(usize, usize)> = vec![];
    for (s, a, b) in words {
        let chars: Vec<char> = s.chars().collect();
        let head = chars.iter().take_while(|c| is_katakana(**c)).count();
        let tail = chars.iter().rev().take_while(|c| is_katakana(**c)).count();
        let (from, to) = if head > 0 { (*a, a + head) } else { (b.saturating_sub(tail), *b) };
        if from >= to || to > *b || from < *a {
            continue;
        }
        match runs.last_mut() {
            Some(r) if r.1 == from => r.1 = to,
            _ => runs.push((from, to)),
        }
    }
    runs
}

/// a と b は、語の境界か、語の中のカタカナの端
pub fn replaced(words: &Words, (a, b): (usize, usize), spelling: &str) -> Words {
    let mut out: Words = vec![];
    for (s, x, y) in words {
        let n = s.chars().count();
        if *y <= a || *x >= b {
            out.push((s.clone(), *x, *y));
            continue;
        }
        if *x < a {
            out.push((s.chars().take(n.saturating_sub(y - a)).collect(), *x, a));
        }
        if *x <= a {
            out.push((spelling.into(), a, b));
        }
        if *y > b {
            out.push((s.chars().skip(b - x).collect(), b, *y));
        }
    }
    out
}

fn in_english(words: &Words, reading: &str) -> Vec<Words> {
    let chars: Vec<char> = reading.chars().collect();
    // 「サクッ」のような擬音語を除く
    let runs = katakana_runs(words).into_iter().filter(|r| r.1 - r.0 > 1 && chars[r.1 - 1] != 'っ');
    let found: Vec<((usize, usize), Vec<String>)> = runs
        .map(|r| (r, ENGLISH.spellings(&chars[r.0..r.1].iter().collect::<String>())))
        .filter(|f| !f.1.is_empty())
        .collect();
    if let [(r, spellings)] = &found[..] {
        return spellings.iter().map(|s| replaced(words, *r, s)).collect();
    }
    if found.is_empty() {
        return vec![];
    }
    let every = found.iter().fold(words.clone(), |w, (r, s)| replaced(&w, *r, &s[0]));
    std::iter::once(every).chain(found.iter().rev().map(|(r, s)| replaced(words, *r, &s[0]))).collect()
}

/// 「dataを送る」のように別の語が続くなら false
/// true にすると、「データを送る」がスペースを押しただけで英語になる
fn ends_in_english(words: &Words) -> bool {
    let last = words.iter().rposition(|w| w.0.chars().any(|c| c.is_ascii_alphabetic()));
    last.is_some_and(|i| words[i + 1..].iter().all(|w| w.0.chars().all(|c| ('ぁ'..='ゖ').contains(&c))))
}

pub fn with_english(rows: Vec<(Words, bool)>, reading: &str) -> Vec<(Words, bool)> {
    let first = rows[0].0.clone();
    let (mut out, mut longest) = (vec![], 0);
    // 「トラストして」が「トラスとして」より後ろのこともあるため、先頭以外も調べる
    for (i, (words, likely)) in rows.into_iter().enumerate() {
        // 「こんてぃニュー」のような不自然な候補には足さない
        let length: usize = katakana_runs(&words).iter().map(|r| r.1 - r.0).sum();
        let count = if kana::is_odd(&words.iter().map(|w| w.0.clone()).collect::<Vec<_>>()) {
            0
        } else if i == 0 {
            usize::MAX
        } else if i >= 12 {
            0
        } else if length > longest {
            2
        } else {
            (likely && length == longest) as usize
        };
        longest = longest.max(length);
        let english = if count > 0 { in_english(&words, reading) } else { vec![] };
        out.push((words, likely));
        out.extend(english.into_iter().take(count).map(|w| {
            let likely = likely && ends_in_english(&w);
            (w, likely)
        }));
    }
    // カタカナの候補が無くても、助詞を除いた全体が英語の読みと一致すれば足す（らん → run）
    let is_kana = |s: &str| s.chars().all(|c| ('ぁ'..='ゖ').contains(&c));
    let stem = first.len() - first.iter().skip(1).rev().take_while(|w| is_kana(&w.0)).count();
    let range = (0, first[stem - 1].2);
    let is_latin = first[..stem].iter().any(|w| w.0.chars().any(|c| c.is_ascii_alphabetic()));
    let at = if is_latin { 1 } else { out.iter().take_while(|r| r.1).count() };
    let more = ENGLISH.exactly(&reading.chars().take(range.1).collect::<String>());
    out.splice(at..at, more.iter().map(|s| (replaced(&first, range, s), is_latin)));
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn english(words: &[(&str, &str)]) -> Vec<String> {
        let (mut at, mut out): (usize, Words) = (0, vec![]);
        for (s, r) in words {
            let n = r.chars().count();
            out.push((s.to_string(), at, at + n));
            at += n;
        }
        let reading: String = words.iter().map(|w| w.1).collect();
        with_english(vec![(out, true)], &reading)
            .iter()
            .skip(1)
            .map(|r| r.0.iter().map(|w| w.0.as_str()).collect())
            .collect()
    }

    #[test]
    fn 文の中のカタカナ語だけを替える() {
        assert_eq!(
            english(&[("この", "この"), ("データベース", "でーたべーす"), ("に", "に")]),
            ["このdatabaseに", "このDatabaseに"]
        );
        assert_eq!(english(&[("コミットし", "こみっとし"), ("た", "た")])[0], "commitした");
        assert_eq!(english(&[("全データ", "ぜんでーた"), ("を", "を")])[0], "全dataを");
        assert!(english(&[("今日", "きょう"), ("は", "は")]).is_empty());
        assert!(english(&[("サクッ", "さくっ"), ("と", "と")]).is_empty());
    }

    #[test]
    fn 二つあれば両方替えたものが先() {
        assert_eq!(
            english(&[("プルリク", "ぷるりく"), ("を", "を"), ("マージ", "まーじ"), ("する", "する")]),
            ["pull requestをmergeする", "プルリクをmergeする", "pull requestをマージする"]
        );
    }

    #[test]
    fn 後ろに別の語が続く英語は小さい窓に出さない() {
        let words = |w: &[&str]| w.iter().map(|s| (s.to_string(), 0, 0)).collect::<Words>();
        for w in [&["data"][..], &["data", "を"], &["continue", "し", "て"], &["今日", "の", "commit"]] {
            assert!(ends_in_english(&words(w)), "{w:?}");
        }
        for w in [&["data", "を", "送る"][..], &["server", "が", "落ち", "た"], &["pull request", "を", "確認"]]
        {
            assert!(!ends_in_english(&words(w)), "{w:?}");
        }
    }

    #[test]
    fn 切れた語もつなげて引く() {
        assert_eq!(
            english(&[("ク", "く"), ("ロー", "ろー"), ("ド", "ど"), ("コード", "こーど"), ("で", "で")])[0],
            "Claude Codeで"
        );
    }

    #[test]
    fn カタカナでない語には全体が合うときだけ足す() {
        assert!(english(&[("欄", "らん"), ("に", "に")]).contains(&"runに".into()));
        assert!(english(&[("欄外", "らんがい"), ("に", "に")]).is_empty());
    }
}
