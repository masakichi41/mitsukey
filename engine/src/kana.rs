//! 通常かなで書く語（engine/kana.tsv）が、漢字に変換されすぎるのを防ぐ
use crate::learned::Learned;
use mitsume_core::lexicon::Edge;
use std::collections::{HashMap, HashSet};
use std::sync::LazyLock;

const KANA_PENALTY: f32 = 2.5;
/// 「!」の行（これより大きくすると、候補の一覧からも消える）
const MISREAD_PENALTY: f32 = 6.0;
/// 「?」の行（「修正入った」は直り、「買い物は行った」は変わらない値）
const SLIGHT_PENALTY: f32 = 1.5;

const TABLE: &str = include_str!("../kana.tsv");

struct Word {
    reading: &'static str,
    surface: &'static str,
    /// 前方一致（頂〜 → 頂く、頂き、頂ける）
    stem: bool,
    /// 直後と直前の読み（空なら条件なし）
    next: Vec<&'static str>,
    before: Vec<&'static str>,
    points: f32,
}

static WORDS: LazyLock<HashMap<char, Vec<Word>>> = LazyLock::new(|| {
    let mut all: HashMap<char, Vec<Word>> = HashMap::new();
    for line in TABLE.lines().filter(|l| !l.starts_with(['#', '^'])) {
        let mut row = line.split('\t');
        let (Some(reading), Some(surface)) = (row.next(), row.next()) else { continue };
        let (reading, points) = match (reading.strip_prefix('!'), reading.strip_prefix('?')) {
            (Some(r), _) => (r, MISREAD_PENALTY),
            (_, Some(r)) => (r, SLIGHT_PENALTY),
            _ => (reading, KANA_PENALTY),
        };
        let word = Word {
            reading: reading.trim_end_matches('〜'),
            surface: surface.trim_end_matches('〜'),
            stem: reading.ends_with('〜'),
            next: row.next().unwrap_or("").split_whitespace().collect(),
            before: row.next().unwrap_or("").split_whitespace().collect(),
            points,
        };
        if let Some(c) = surface.chars().next() {
            all.entry(c).or_default().push(word);
        }
    }
    all
});

/// 登録語を out の加点で見分けるため、学習の加点より先に呼ぶ
pub fn lean(reading: &str, edges: &[Edge], learned: &Learned, out: &mut [f32]) {
    let at: Vec<usize> = reading.char_indices().map(|c| c.0).chain([reading.len()]).collect();
    for (i, e) in edges.iter().enumerate() {
        let Some(words) = e.surface.chars().next().and_then(|c| WORDS.get(&c)) else { continue };
        let (start, end) = (at[e.start as usize], at[e.end as usize]);
        let (left, span, rest) = (&reading[..start], &reading[start..end], &reading[end..]);
        let found = words.iter().find(|w| {
            let same = if w.stem {
                span.starts_with(w.reading) && e.surface.starts_with(w.surface)
            } else {
                span == w.reading && e.surface == w.surface
            };
            same && (w.next.is_empty() || w.next.iter().any(|n| rest.starts_with(n)))
                && (w.before.is_empty() || w.before.iter().any(|b| left.ends_with(b)))
        });
        // 登録語と、ユーザーが選び直した表記は下げない
        if let Some(w) = found.filter(|_| out[i] <= 0.0 && !learned.picked(span).contains(&e.surface)) {
            out[i] -= w.points;
        }
    }
}

static REPLIES: LazyLock<HashSet<&str>> =
    LazyLock::new(|| TABLE.lines().filter_map(|l| l.strip_prefix('^')).flat_map(str::split_whitespace).collect());

/// 文頭の返事やあいさつか（「うん」が「運」になるのを防ぐ）
pub fn is_reply(context: &str, input: &str) -> bool {
    let marks = ['。', '！', '？', '!', '?', '…', '\n'];
    (context.is_empty() || context.ends_with(marks))
        && REPLIES.contains(input.trim_end_matches(marks).trim_end_matches('、'))
}

const ENDINGS: [&str; 18] = [
    "マス",
    "デス",
    "マシタ",
    "デシタ",
    "デスガ",
    "デアル",
    "クダサイ",
    "カラ",
    "マデ",
    "ヨリ",
    "ダケ",
    "ナド",
    "ハズ",
    "ニハ",
    "ニモ",
    "トハ",
    "デハ",
    "ノデ",
];

/// 助詞や活用語尾だけがカタカナの、不自然な表記か（日本ノ、シて、ありマス）
pub fn is_odd(words: &[String]) -> bool {
    let (kana, kanji) = (|c: &char| ('ぁ'..='ゖ').contains(c), |c: &char| ('一'..='龥').contains(c));
    let katakana = |c: &char| ('ァ'..='ヶ').contains(c) || *c == 'ー';
    // (文字, その文字を含む語の文字数)
    let text: Vec<(char, usize)> = words
        .iter()
        .flat_map(|w| {
            let n = w.chars().count();
            w.chars().map(move |c| (c, n))
        })
        .collect();
    let alone = text.iter().enumerate().any(|(i, (c, n))| {
        let (left, right) = (i.checked_sub(1).map(|j| &text[j]), text.get(i + 1));
        let is = |t: Option<&(char, usize)>, f: &dyn Fn(&char) -> bool| t.is_some_and(|t| f(&t.0));
        // 「3ヶ月」と、連続するカタカナ
        if !katakana(c) || ['ヶ', 'ヵ', 'ー'].contains(c) || is(left, &katakana) || is(right, &katakana) {
            return false;
        }
        // 「コの字」
        if is(right, &|r| *r == 'の') && is(text.get(i + 2), &|r| *r == '字') {
            return false;
        }
        // 「二ノ宮」のような名前（「日本ノ会社」は含めない）
        let name = is(left, &kanji)
            && is(right, &kanji)
            && (*n > 1 || left.is_some_and(|l| l.1 == 1) && right.is_some_and(|r| r.1 == 1));
        is(left, &kana) || is(right, &kana) || left.is_some() && !name && "ノハガヲニトモデヘヤナ".contains(*c)
    });
    alone
        || words.windows(2).any(|w| match w[0].chars().last() {
            Some(c) if katakana(&c) => false,
            // 「会議デモ」は自然な表記
            Some(c) => ENDINGS.contains(&w[1].as_str()) || w[1] == "デモ" && kana(&c),
            None => false,
        })
}

#[cfg(test)]
mod tests {
    use super::*;
    use mitsume_core::history::{Committed, History};

    fn edge(start: u16, end: u16, surface: &str) -> Edge {
        Edge {
            start,
            end,
            surface: surface.into(),
            kinds: 0,
            mozc_rank: 0,
            mozc_cost: 0,
            sudachi_rank: 0,
            sudachi_cost: 0,
        }
    }

    #[test]
    fn 表を読める() {
        let kana = |s: &str| !s.is_empty() && s.chars().all(|c| ('ぁ'..='ゖ').contains(&c) || c == 'ー');
        let words: Vec<&Word> = WORDS.values().flatten().collect();
        assert_eq!(words.len(), TABLE.lines().filter(|l| !l.starts_with(['#', '^'])).count());
        assert!(words.iter().all(|w| kana(w.reading)
            && w.next.iter().chain(&w.before).all(|n| kana(n))
            && w.surface.chars().any(|c| ('一'..='龥').contains(&c))));
        assert!(REPLIES.iter().all(|r| kana(r)));
    }

    #[test]
    fn 表の語だけを下げ_選び直した表記は下げない() {
        let reading = "いただいたなんか";
        let edges = [edge(0, 4, "頂い"), edge(0, 4, "いただい"), edge(5, 7, "何"), edge(5, 7, "難")];
        let mut learned = Learned::default();
        let lowered = |learned: &Learned, first: f32| {
            let mut out = [first, 0.0, 0.0, 0.0];
            lean(reading, &edges, learned, &mut out);
            out
        };
        assert_eq!(lowered(&learned, 0.0), [-KANA_PENALTY, 0.0, -MISREAD_PENALTY, 0.0]);
        // 登録語の加点がある場合
        assert_eq!(lowered(&learned, 1.5), [1.5, 0.0, -MISREAD_PENALTY, 0.0]);
        let (mut history, now) = (History::new(), learned.next());
        history
            .commit(reading, &[Committed { start: 0, end: 4, surface: "頂い".into(), chosen: true }], now, |_, _| {
                false
            })
            .unwrap();
        learned.commit(&history, now, |_, _| true);
        assert_eq!(lowered(&learned, 0.0), [0.0, 0.0, -MISREAD_PENALTY, 0.0]);
    }

    #[test]
    fn 前後の読みを見る() {
        let lowered = |reading: &str, e: Edge| {
            let mut out = [0.0];
            lean(reading, &[e], &Learned::default(), &mut out);
            out[0]
        };
        assert_eq!(
            ["なんか", "なんなの", "なんの"].map(|r| lowered(r, edge(0, 2, "何"))),
            [-MISREAD_PENALTY, -KANA_PENALTY, 0.0]
        );
        assert_eq!(lowered("なんかいか", edge(0, 4, "何回")), 0.0);
        assert_eq!(["それはいった", "そこにいった"].map(|r| lowered(r, edge(3, 5, "行っ"))), [-SLIGHT_PENALTY, 0.0]);
    }

    #[test]
    fn 使わない形を見分ける() {
        let odd = |s: &str| is_odd(&s.split('/').map(String::from).collect::<Vec<_>>());
        for s in [
            "日本/ノ",
            "項目/ヲ",
            "近く/に/ハ",
            "シ/て",
            "し/テ",
            "コ/の",
            "とオっても",
            "ほし/イ",
            "会議/で/ス",
            "あり/マス",
            "便利/デス",
            "学校/カラ",
            "いつ/デモ",
            "予定/ですゥ",
            "日本/ノ/会社",
        ] {
            assert!(odd(s), "{s}");
        }
        for s in [
            "これ/は/テスト",
            "ムリ",
            "サボる",
            "3/ヶ月",
            "ア/行",
            "コ/の/字",
            "二/ノ/宮",
            "二ノ宮",
            "御茶ノ水/駅",
            "項目/ア",
            "ダメ/です",
            "データ/の",
            "ト長調",
            "会議/デモ",
            "オーダー/メイド",
            "燃える/ゴミ",
            "シャツ/を",
            "ヶ/所",
        ] {
            assert!(!odd(s), "{s}");
        }
    }

    #[test]
    fn 返事は文の頭で打ったときだけ() {
        assert!(is_reply("", "うん"));
        assert!(is_reply("明日は3時からです。", "はい！"));
        assert!(!is_reply("今日は", "うん"));
        assert!(!is_reply("", "うんどう"));
    }
}
