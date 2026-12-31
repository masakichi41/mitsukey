//! Mitsume を使う変換エンジン（Swift から呼ぶ C API は ffi.rs）
use learned::Learned;
use mitsume_core::engine::{Candidate, Conversion};
use mitsume_core::history::Committed;
use mitsume_core::lexicon::Edge;
use mitsume_ggml::GgmlRuntime;
use rows::{Words, edge_surfaces, katakana_runs, replaced};
use std::collections::{HashMap, HashSet};
use std::ops::{Deref, DerefMut};
use std::panic::{AssertUnwindSafe, catch_unwind, resume_unwind};
use std::sync::{Arc, LazyLock, Mutex, MutexGuard};

mod candidates;
mod emoji;
mod english;
mod ffi;
mod kana;
mod learned;
mod lm;
mod registry;
mod rows;
mod spelling;

static ENGLISH: LazyLock<english::English> = LazyLock::new(english::English::new);

pub struct Engine {
    rt: GgmlRuntime,
    learned: Arc<Mutex<Learned>>,
    /// 登録語の (読み, 表記)（オフの間は空）
    words: HashSet<(String, String)>,
    /// オフの間も含めた登録語（辞書から削除された語の検出用）
    known: HashSet<(String, String)>,
    /// 入力途中の変換には出さず、候補の先頭にだけ出す登録語（キーは読み）
    listed: HashMap<String, Vec<String>>,
    shows_emoji: bool,
}

impl Engine {
    fn learned(&self) -> MutexGuard<'_, Learned> {
        self.learned.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// 学習を外して f を実行する（Mitsume の履歴も、辞書に無い表記を候補に足すため外す）
    fn unlearned<T>(&mut self, f: impl FnOnce(&mut Self) -> T) -> T {
        let history = std::mem::take(self.rt.engine.history_mut());
        self.learned().bonus_paused = true;
        let out = catch_unwind(AssertUnwindSafe(|| f(self)));
        self.learned().bonus_paused = false;
        *self.rt.engine.history_mut() = history;
        out.unwrap_or_else(|e| resume_unwind(e))
    }

    /// 学習する語の選別（助詞や記号の除外など）は Mitsume の履歴に任せ、その結果を learned に写す
    fn commit(&mut self, reading: &str, words: &[Committed]) -> Result<(), String> {
        let now = self.learned().next();
        self.rt.engine.commit(reading, words, Some(now)).map_err(|e| e.to_string())?;
        let chars: Vec<char> = reading.chars().collect();
        // 登録語は使用回数しか記録されないため、選び直したことを履歴に直接加える
        let own: Vec<Committed> = words
            .iter()
            .filter(|w| {
                w.chosen
                    && self
                        .rt
                        .engine
                        .user_lexicon()
                        .get(&chars[w.start..w.end].iter().collect::<String>(), &w.surface)
                        .is_some()
            })
            .cloned()
            .collect();
        self.rt.engine.history_mut().commit(reading, &own, now, |_, _| false).map_err(|e| e.to_string())?;
        let chosen = |r: &str, s: &str| {
            words.iter().any(|w| {
                w.chosen && s.contains(&w.surface) && r.contains(&chars[w.start..w.end].iter().collect::<String>())
            })
        };
        self.learned().commit(self.rt.engine.history(), now, chosen);
        Ok(())
    }
}

impl Deref for Engine {
    type Target = GgmlRuntime;
    fn deref(&self) -> &GgmlRuntime {
        &self.rt
    }
}
impl DerefMut for Engine {
    fn deref_mut(&mut self) -> &mut GgmlRuntime {
        &mut self.rt
    }
}

/// 文脈が明確でなければ、同じ読みのほかの語より後ろに回す
const AWKWARD: [&str; 26] = [
    "性交", "性器", "性感", "精子", "精液", "射精", "子宮", "肛門", "陰部", "陰茎", "陰毛", "膣", "包茎", "童貞",
    "自慰", "愛撫", "勃起", "痴漢", "痴女", "強姦", "姦淫", "淫行", "淫乱", "娼婦", "浣腸", "大便",
];

/// かなで入力した語が記号になる変換（マイナス → -、ぜろ → 0）
fn is_sign(surface: &str, length: usize) -> bool {
    length > 1
        && (["0", "０"].contains(&surface) || !surface.is_empty() && surface.chars().all(|c| !c.is_alphanumeric()))
}

const AWKWARD_PENALTY: f32 = 5.0;

/// 数字キーを使わずに入力され、英字に接している数（Claudeに → Claude2）
fn is_spoken_number(c: &Candidate, conv: &Conversion, keys: &[char]) -> bool {
    let words: Vec<(String, usize)> = conv
        .path_segments(&c.path)
        .iter()
        .map(|s| (conv.text(&s.edges), conv.key_positions.get(s.start).copied().unwrap_or(0)))
        .collect();
    let is_latin = |i: usize| words.get(i).is_some_and(|w| w.0.chars().any(|c| c.is_ascii_alphabetic()));
    words.iter().enumerate().any(|(i, (text, at))| {
        text.starts_with(|c: char| c.is_numeric())
            && !keys.get(*at).is_some_and(|k| k.is_ascii_digit())
            && (i > 0 && is_latin(i - 1) || is_latin(i + 1))
    })
}

fn penalty(c: &Candidate, conv: &Conversion, length: usize) -> f32 {
    if c.user {
        return 0.0;
    }
    let awkward = AWKWARD.iter().any(|w| c.text.contains(w));
    let sign = is_sign(&c.text, length)
        || conv.path_segments(&c.path).iter().any(|s| is_sign(&conv.text(&s.edges), s.end - s.start));
    if awkward || sign { AWKWARD_PENALTY } else { 0.0 }
}

fn converted(
    rt: &mut GgmlRuntime,
    context: &str,
    input: &str,
    keys: bool,
    limit: usize,
) -> Result<(Vec<Candidate>, Conversion), String> {
    let reply = !keys && kana::is_reply(context, input);
    // 返事のかなは上位に入らないことがあり、keys の変換は減点で順位が変わるため、多めに求める
    let k = if reply {
        limit.max(30)
    } else if keys {
        limit.max(5)
    } else {
        limit
    };
    // キャッシュの再利用に失敗した場合は、最初から計算し直す
    let (mut list, conv) =
        lm::convert(rt, context, input, keys, k).or_else(|_| lm::convert(rt, context, input, keys, k))?;
    let typed: Vec<char> = input.chars().collect();
    list.iter_mut().for_each(|c| {
        c.score -= penalty(c, &conv, typed.len())
            + if keys && is_spoken_number(c, &conv, &typed) { AWKWARD_PENALTY } else { 0.0 }
    });
    list.sort_by(|a, b| b.score.total_cmp(&a.score));
    // 不自然な表記を残すと、候補の少ない長い文では、最初のスペースで「思っていマス」になる
    // 1番目は文脈で選ばれたものなので残す
    let mut n = 0;
    list.retain(|c| {
        n += 1;
        n == 1 || !kana::is_odd(&edge_surfaces(&conv, c))
    });
    if reply {
        if let Some(i) = list.iter().position(|c| c.text == input) {
            list[i].score = list[0].score;
            list[..=i].rotate_right(1);
        }
    }
    list.truncate(limit);
    Ok((list, conv))
}

fn table(text: &'static str) -> impl Iterator<Item = (&'static str, &'static str)> {
    text.lines().filter(|l| !l.starts_with('#')).filter_map(|l| l.split_once('\t'))
}

/// 読みに対応しない意訳（ジェミニ → 双子座）
static GLOSSES: LazyLock<Vec<(&str, &str)>> = LazyLock::new(|| table(include_str!("../glosses.tsv")).collect());

/// 意訳を辞書の候補から除く（登録語は対象外）
fn remove_glosses(reading: &str, edges: &mut Vec<Edge>) {
    for (r, surface) in GLOSSES.iter() {
        // 「^」の付いた読みは、未確定文字列の先頭だけが対象
        let (r, first) = r.strip_prefix('^').map_or((*r, false), |r| (r, true));
        for (at, _) in reading.match_indices(r).take_while(|(at, _)| !first || *at == 0) {
            let start = reading[..at].chars().count();
            let span = (start as u16, (start + r.chars().count()) as u16);
            edges.retain(|e| (e.start, e.end) != span || e.surface != *surface);
        }
    }
}

static SYMBOLS: LazyLock<HashMap<&str, Vec<&str>>> =
    LazyLock::new(|| table(include_str!("../symbols.tsv")).map(|(r, s)| (r, s.split(' ').collect())).collect());

fn is_symbols(reading: &str) -> bool {
    !reading.is_empty() && reading.chars().all(|c| !c.is_alphanumeric() || c == 'ー')
}

impl Engine {
    /// 点数に関係なく、入力の停止時やスペースで出す候補の (種類, 文全体の語の並び)
    /// spelling と marks は、サジェストウィンドウには出さず、スペースを押したときだけ使う
    fn hints(&self, words: &Words, reading: &str) -> Vec<(&'static str, Words)> {
        let (chars, learned) = (reading.chars().collect::<Vec<_>>(), self.learned());
        let part = |a: usize, b: usize| chars[a..b].iter().collect::<String>();
        let mut out: Vec<(&'static str, Words)> = vec![];
        // 末尾の句読点を除き、その前の語を対象にする
        let end = chars.iter().rposition(|c| !BREAKS.contains(*c)).map_or(0, |i| i + 1);
        let starts: Vec<usize> = words.iter().map(|w| w.1).filter(|a| *a < end).collect();
        if let Some((a, own)) = starts.iter().find_map(|a| Some((*a, self.listed.get(&part(*a, end))?))) {
            out.extend(own.iter().map(|s| ("registered", replaced(words, (a, end), s))));
        }
        for (a, b) in katakana_runs(words).into_iter().rev().take(3).filter(|r| r.1 - r.0 > 1 && chars[r.1 - 1] != 'っ')
        {
            // 分かれた語（ク・ロー・ド）も1語ずつ調べる
            let kind = if words.iter().filter(|w| a < w.2 && w.1 < b).all(|w| learned.has(&part(w.1, w.2), Some(&w.0)))
            {
                "spelling"
            } else {
                "english"
            };
            out.extend(ENGLISH.chosen(&part(a, b)).iter().take(2).map(|s| (kind, replaced(words, (a, b), s))));
        }
        // 文末の「。。。」は、その部分だけを置き換える
        let tail = chars.iter().rposition(|c| c.is_alphanumeric()).map_or(0, |i| i + 1);
        let from = if is_symbols(reading) || chars.len() - tail < 2 { 0 } else { tail };
        let name = part(from, chars.len());
        let fits = if is_symbols(&name) {
            name.chars().count() > 1 || !BREAKS.contains(&name)
        } else {
            chars.len() > 2 && !learned.has(&name, None)
        };
        if let (true, Some(s)) = (self.shows_emoji, emoji::runs(&name).first()) {
            out.push(("marks", replaced(words, (from, chars.len()), s)));
        }
        if let (true, Some(symbols)) = (fits, SYMBOLS.get(name.as_str())) {
            out.extend(
                symbols
                    .iter()
                    .filter(|s| self.shows_emoji || !emoji::is_emoji(s))
                    .take(4)
                    .map(|s| ("symbol", replaced(words, (from, chars.len()), s))),
            );
        }
        out
    }
}

/// 文末のたびにサジェストウィンドウが出るのを防ぐため、1文字だけなら記号の候補を出さない
const BREAKS: &str = "、。！？「」…";

#[cfg(test)]
mod tests {
    mod real;
}
