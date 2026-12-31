//! Mitsume を Swift から呼ぶための C API（結果は JSON）
use learned::Learned;
use mitsume_core::engine::{Candidate, Conversion, FILTER, SPELLING, TYPED_LIKE};
use mitsume_core::features::UNK;
use mitsume_core::history::{Committed, History, HistoryScoring};
use mitsume_core::lexicon::Edge;
use mitsume_core::signs::Version;
use mitsume_core::style::{HALF, Style, UNSET};
use mitsume_core::user_lexicon::{Entry, Kind, Scoring, UserLexicon};
use mitsume_ggml::{DeviceMode, GgmlRuntime, RuntimeOptions};
use serde_json::{Value, json};
use std::collections::{HashMap, HashSet};
use std::ffi::{CStr, CString, c_char};
use std::io::Write;
use std::ops::{Deref, DerefMut};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::panic::{AssertUnwindSafe, catch_unwind, resume_unwind};
use std::path::Path;
use std::sync::{Arc, LazyLock, Mutex, MutexGuard};

mod emoji;
mod english;
mod kana;
mod learned;
mod lm;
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

unsafe fn text<'a>(p: *const c_char) -> &'a str {
    if p.is_null() { "" } else { CStr::from_ptr(p).to_str().unwrap_or("") }
}

fn give(v: Value) -> *mut c_char {
    CString::new(v.to_string()).map(CString::into_raw).unwrap_or(std::ptr::null_mut())
}

/// Rust の panic を Swift 側に伝播させない
fn guarded(f: impl FnOnce() -> Result<Value, String>) -> *mut c_char {
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(v)) => give(v),
        Ok(Err(e)) => {
            eprintln!("mitsukey-engine: {e}");
            std::ptr::null_mut()
        }
        Err(_) => std::ptr::null_mut(),
    }
}

/// threads は 0 なら自動
#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_open(model_dir: *const c_char, gpu: bool, threads: i32) -> *mut Engine {
    let dir = text(model_dir).to_owned();
    catch_unwind(move || {
        let mut o = RuntimeOptions::default();
        o.n_threads = threads;
        o.device = if gpu { DeviceMode::Gpu } else { DeviceMode::Cpu };
        let mut rt = GgmlRuntime::open(Path::new(&dir), o).map_err(|e| eprintln!("mitsukey-engine: {e}")).ok()?;
        // 全角の数字は、Swift 側が設定に応じて変換する
        rt.set_style(Style { numerals: UNSET, alnum_width: HALF, symbol_width: UNSET, native_counts: UNSET });
        // 語の学習は learned.rs で行い、Mitsume の履歴には数の書き方だけを任せる
        rt.engine.set_history_scoring(HistoryScoring {
            number: 1.0,
            default: 1.0,
            kept_cap: 1.5,
            cap: 7.0,
            half_life_days: 30.0,
            ..HistoryScoring::OFF
        });
        let learned = Arc::new(Mutex::new(Learned::default()));
        let shared = learned.clone();
        rt.engine.learned = Some(Box::new(move |reading, edges, bonus| {
            let learned = shared.lock().unwrap_or_else(|e| e.into_inner());
            kana::lean(reading, edges, &learned, bonus);
            learned.bonus(reading, edges, bonus);
        }));
        // モデルに履歴を読ませると、一度選んだ不自然な語が別の文にも出やすくなる
        rt.engine.set_input_history_enabled(false);
        // 既定値の 4 だと、無関係な文にも登録語が紛れ込む
        rt.engine.set_user_scoring(Scoring { a: 1.5, ..Default::default() });
        // システムフォントで表示できるバージョンまで
        rt.engine.set_emoji(Version(17, 0));
        FILTER.get_or_init(|| remove_glosses);
        SPELLING.get_or_init(|| spelling::bonus);
        TYPED_LIKE.get_or_init(|| spelling::typed_like);
        if let Some(words) = spelling::lexicon(&Path::new(&dir).join("english.dat")) {
            rt.engine.set_english(words);
        }
        LazyLock::force(&ENGLISH);
        let mut engine = Engine {
            rt,
            learned,
            words: HashSet::new(),
            known: HashSet::new(),
            listed: HashMap::new(),
            shows_emoji: true,
        };
        engine.register(vec![], true);
        Some(Box::into_raw(Box::new(engine)))
    })
    .ok()
    .flatten()
    .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_close(rt: *mut Engine) {
    if !rt.is_null() {
        drop(Box::from_raw(rt));
    }
}

#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_free_string(p: *mut c_char) {
    if !p.is_null() {
        drop(CString::from_raw(p));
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

/// 内蔵の語と英字の登録語に最初から与える使用回数（登録語の強さは ln(1 + 使用回数)）
const STRONG: u32 = 11;

impl Engine {
    /// words は (読み, 表記, 入力途中の変換にも出すか)、戻り値は学習を変更したか
    /// uses が false の間、登録語の学習は消さずに退避する
    fn register(&mut self, words: Vec<(String, String, bool)>, uses: bool) -> bool {
        let all: HashSet<_> = words.iter().map(|w| (w.0.clone(), w.1.clone())).collect();
        let words = if uses { words } else { vec![] };
        let mut user = UserLexicon::new();
        let mut add = |reading: &str, surface: &str, count: u32| {
            // 「〜い」で終わる語は、活用できるよう形容詞として登録する（Apple のユーザ辞書と同じ）
            let kind = if reading.ends_with('い') && surface.ends_with('い') { Kind::Adjective } else { Kind::Noun };
            user.add(Entry { reading: reading.into(), surface: surface.into(), kind, count, last_selected: None })
                .is_ok()
        };
        let mut live = HashSet::new();
        self.listed.clear();
        for (r, s, is_live) in &words {
            // 65文字以上や改行を含む語、記号の読みは、変換エンジンが受け付けないため候補にだけ出す
            if *is_live && add(r, s, if r.is_ascii() { STRONG } else { 0 }) {
                live.insert(r.as_str());
            } else {
                self.listed.entry(r.clone()).or_default().push(s.clone());
            }
        }
        // 同じ読みの登録語があれば、内蔵の語は入れない
        for (reading, surface) in table(include_str!("../words.tsv")).filter(|w| !live.contains(w.0)) {
            add(reading, surface, STRONG);
        }
        self.rt.set_user_lexicon(user);
        // 辞書から削除された語は、学習からも消す
        let gone: Vec<_> = self.known.difference(&all).cloned().collect();
        self.words = if uses { all.clone() } else { HashSet::new() };
        let mut forgot = gone
            .iter()
            .filter(|(r, s)| self.rt.engine.history_mut().forget(r, s) | self.learned().forget(r, s))
            .count();
        // 起動直後は辞書の読み込み前で空のため、退避した学習を動かさない
        if !all.is_empty() {
            forgot += self.park(&all, uses) as usize;
        }
        self.known = all;
        // 旧バージョンの絵文字の移行（登録した絵文字と区別するため、words の更新後に行う）
        let Engine { rt, words, learned, .. } = self;
        let moved = learned
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .split_faces(rt.engine.history_mut(), |r, s| emoji::is_emoji(s) && !words.contains(&(r.into(), s.into())));
        forgot + moved > 0
    }

    /// 登録語の学習を、オフなら退避し、オンなら復元する（退避中に削除された語は復元しない）
    fn park(&mut self, all: &HashSet<(String, String)>, uses: bool) -> bool {
        let parked = self.learned().parked.take();
        match (parked, uses) {
            (None, false) => {
                let rows: String = all
                    .iter()
                    .map(|(r, s)| {
                        self.rt.engine.history_mut().forget(r, s);
                        self.learned().take(r, s)
                    })
                    .collect();
                self.learned().parked = Some(rows);
            }
            (Some(rows), true) => {
                self.put_back(&rows);
                let old = History::parse(&rows, Path::new("parked"))
                    .map(|h| h.items().iter().map(|i| (i.reading.clone(), i.surface.clone())).collect::<Vec<_>>())
                    .unwrap_or_default();
                for (r, s) in old.iter().filter(|w| !all.contains(w)) {
                    self.rt.engine.history_mut().forget(r, s);
                    self.learned().forget(r, s);
                }
            }
            (parked, _) => {
                self.learned().parked = parked;
                return false;
            }
        }
        true
    }

    /// Learned::take が返した行を復元する
    fn put_back(&mut self, rows: &str) -> bool {
        let parsed = |text: &str| History::parse(text, Path::new("restore"));
        let Ok(old) = parsed(rows) else { return false };
        // Mitsume の履歴には1語だけ追加する API が無いため、全体を書き出して読み直す
        for i in old.items() {
            self.rt.engine.history_mut().forget(&i.reading, &i.surface);
        }
        let Ok(whole) = parsed(&(self.rt.engine.history().to_tsv() + rows)) else { return false };
        self.rt.engine.set_history(whole);
        self.learned().restore(&old, rows);
        true
    }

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

/// 戻り値: [{score, words: [[表記, 開始, 終了]...]}...]
/// keys が false なら、末尾に Engine::hints の [{kind, words}...] が続く
#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_convert(
    rt: *mut Engine,
    context: *const c_char,
    input: *const c_char,
    keys: bool,
    limit: u32,
) -> *mut c_char {
    if rt.is_null() {
        return std::ptr::null_mut();
    }
    let (rt, context, input) = (&mut *rt, text(context), text(input));
    guarded(|| {
        let (list, conv) = converted(rt, context, input, keys, limit as usize)?;
        let mut out: Vec<(f32, Vec<(String, usize, usize)>)> = vec![];
        for c in &list {
            // 言語モデルで並べ替えた後は conv 内の番号とずれるため、候補の path から語に分ける
            let segments = conv.path_segments(&c.path);
            // keys なら、位置をキー入力の番号に直し、対応するキー入力の無い語は隣の語につなげる
            let at = |p: usize| if keys { conv.key_positions.get(p).copied() } else { Some(p) };
            let mut words: Vec<(String, usize, usize)> = vec![];
            for s in &segments {
                let (a, b) = (
                    at(s.start).ok_or("キー入力の位置を特定できません")?,
                    at(s.end).ok_or("キー入力の位置を特定できません")?,
                );
                match words.last_mut() {
                    Some(l) if a == b || l.1 == l.2 => {
                        l.0.push_str(&conv.text(&s.edges));
                        l.2 = b;
                    }
                    _ => words.push((conv.text(&s.edges), a, b)),
                }
            }
            out.push((c.score, words));
        }
        // 以前に選び直した表記を先頭に出す（Apple と同じ）
        if let (false, Some(s)) = (keys || is_symbols(input), rt.learned().picked(input).into_iter().next()) {
            let score = out.first().map_or(0.0, |c| c.0);
            out.retain(|c| c.1.iter().map(|w| w.0.as_str()).collect::<String>() != s);
            out.insert(0, (score, vec![(s, 0, input.chars().count())]));
        }
        let hints = if keys { vec![] } else { out.first().map_or(vec![], |c| rt.hints(&c.1, input)) };
        Ok(out
            .iter()
            .map(|(score, words)| json!({"score": score, "words": words}))
            .chain(hints.iter().map(|(kind, words)| json!({"words": words, "kind": kind})))
            .collect())
    })
}

/// 戻り値: [{words: [[表記, 開始, 終了]...], likely}...]
/// 並び順は、選び直した表記、候補にだけ出す登録語、文としての変換結果、その他（点数順）
#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_candidates(
    rt: *mut Engine,
    context: *const c_char,
    reading: *const c_char,
    limit: u32,
) -> *mut c_char {
    if rt.is_null() {
        return std::ptr::null_mut();
    }
    let (rt, context, reading) = (&mut *rt, text(context), text(reading));
    guarded(|| {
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
                symbols
                    .iter()
                    .enumerate()
                    .map(|(i, s)| (vec![(s.to_string(), 0, length)], alone || length >= 3 && i < 4)),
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
    })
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

type Words = Vec<(String, usize, usize)>;

const ODD_PENALTY: f32 = 10.0;

/// 辞書の語ごとに分けた表記
fn edge_surfaces(conv: &Conversion, c: &Candidate) -> Vec<String> {
    if c.path.is_empty() {
        return vec![c.text.clone()];
    }
    conv.path_segments(&c.path).iter().flat_map(|s| &s.edges).map(|e| conv.text(&[*e])).collect()
}

fn spelled(conv: &Conversion, c: &Candidate, length: usize) -> Words {
    if c.path.is_empty() {
        return vec![(c.text.clone(), 0, length)];
    }
    conv.path_segments(&c.path).iter().map(|s| (conv.text(&s.edges), s.start, s.end)).collect()
}

fn is_katakana(c: char) -> bool {
    ('ァ'..='ヶ').contains(&c) || c == 'ー'
}

/// 「コミットし」のような語は、カタカナの部分だけを範囲に含める
fn katakana_runs(words: &Words) -> Vec<(usize, usize)> {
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
fn replaced(words: &Words, (a, b): (usize, usize), spelling: &str) -> Words {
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

fn with_english(rows: Vec<(Words, bool)>, reading: &str) -> Vec<(Words, bool)> {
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

/// words: [[表記, 開始, 終了, 選び直したか]...]
#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_learn(rt: *mut Engine, reading: *const c_char, words: *const c_char) -> bool {
    if rt.is_null() {
        return false;
    }
    let (rt, reading, words) = (&mut *rt, text(reading), text(words));
    let done = guarded(|| {
        let mut words: Vec<(String, usize, usize, bool)> = serde_json::from_str(words).map_err(|e| e.to_string())?;
        let chars: Vec<char> = reading.chars().collect();
        if words.iter().any(|w| w.1 >= w.2 || w.2 > chars.len()) {
            return Err("語の範囲が読みと合いません".into());
        }
        // 学習すると「やじるし」が毎回「→」になるため、記号、意訳、候補にだけ出す登録語は除く
        // 絵文字は、選んだことだけを別に記録する（登録語の絵文字は通常の語として扱う）
        words.retain(|w| {
            let r: String = chars[w.1..w.2].iter().collect();
            if emoji::is_emoji(&w.0) && !rt.words.contains(&(r.clone(), w.0.clone())) {
                if w.3 && !is_symbols(&r) {
                    let now = rt.learned().next();
                    rt.learned().choose_face(&r, &w.0, now);
                }
                return false;
            }
            !SYMBOLS.get(r.as_str()).is_some_and(|s| s.contains(&w.0.as_str()))
                && !GLOSSES.contains(&(r.as_str(), w.0.as_str()))
                && !rt.listed.get(&r).is_some_and(|l| l.contains(&w.0))
        });
        let committed: Vec<Committed> =
            words.iter().map(|w| Committed { surface: w.0.clone(), start: w.1, end: w.2, chosen: w.3 }).collect();
        rt.commit(reading, &committed)?;
        // 選び直した部分が2語以上なら、つなげた形も学習し、同じ読みでそのまま出す
        // 登録語を含む場合は、辞書から削除した後に残ってしまうため除く
        let is_own = |w: &Committed| rt.words.contains(&(chars[w.start..w.end].iter().collect(), w.surface.clone()));
        let runs: Vec<_> = committed
            .chunk_by(|a, b| a.chosen && b.chosen && a.end == b.start)
            .filter(|r| r.len() > 1 && !r.iter().any(is_own))
            .collect();
        for run in runs {
            let whole = Committed {
                surface: run.iter().map(|w| w.surface.as_str()).collect(),
                start: run[0].start,
                end: run[run.len() - 1].end,
                chosen: true,
            };
            rt.commit(reading, &[whole])?;
        }
        Ok(json!(true))
    });
    let ok = !done.is_null();
    mitsukey_engine_free_string(done);
    ok
}

#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_load_learning(rt: *mut Engine, dir: *const c_char) {
    if rt.is_null() {
        return;
    }
    let (rt, path) = (&mut *rt, Path::new(text(dir)).join("history.tsv"));
    if !path.exists() {
        return;
    }
    match History::load(&path) {
        Ok(mut h) => {
            GLOSSES.iter().for_each(|(r, s)| {
                h.forget(r, s);
            });
            *rt.learned() = Learned::new(&h, &std::fs::read_to_string(&path).unwrap_or_default());
            rt.engine.set_history(h)
        }
        Err(e) => {
            eprintln!("mitsukey-engine: 学習を読めません {}: {e}", path.display());
            let _ = std::fs::rename(&path, path.with_extension("broken"));
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_save_learning(rt: *mut Engine, dir: *const c_char) -> bool {
    if rt.is_null() {
        return false;
    }
    // 書き込み中にクラッシュしても元の内容が残るよう、別名で書いてから置き換える
    let (rt, path) = (&*rt, Path::new(text(dir)).join("history.tsv"));
    let temporary = path.with_extension("new");
    // 入力した語を含むため、作成時から 0600 にする（残っていた書きかけのファイルも権限を直す）
    let only_me = std::fs::Permissions::from_mode(0o600);
    let file = rt.learned().file(rt.engine.history());
    let r = std::fs::OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&temporary)
        .and_then(|mut f| f.set_permissions(only_me).and_then(|_| f.write_all(file.as_bytes())))
        .and_then(|_| std::fs::rename(&temporary, &path));
    if let Err(e) = &r {
        eprintln!("mitsukey-engine: 学習を保存できません {e}");
    }
    r.is_ok()
}

#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_clear_learning(rt: *mut Engine) {
    if rt.is_null() {
        return;
    }
    let rt = &mut *rt;
    rt.engine.history_mut().clear();
    let parked = rt.learned().parked.take().map(|_| String::new());
    *rt.learned() = Learned::default();
    rt.learned().parked = parked;
}

/// 戻り値は mitsukey_engine_restore で元に戻せる行（学習していなければ空）
#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_forget(
    rt: *mut Engine,
    reading: *const c_char,
    surface: *const c_char,
) -> *mut c_char {
    if rt.is_null() {
        return std::ptr::null_mut();
    }
    let (rt, reading, surface) = (&mut *rt, text(reading), text(surface));
    rt.engine.history_mut().forget(reading, surface);
    let rows = rt.learned().take(reading, surface);
    CString::new(rows).map(CString::into_raw).unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_restore(rt: *mut Engine, rows: *const c_char) -> bool {
    if rt.is_null() {
        return false;
    }
    (*rt).put_back(text(rows))
}

#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_show_emoji(rt: *mut Engine, on: bool) {
    if !rt.is_null() {
        (*rt).shows_emoji = on;
    }
}

/// words: [[読み, 表記, 入力途中の変換にも出すか]...]、戻り値: 学習を変更し、保存が必要か
#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_set_words(rt: *mut Engine, words: *const c_char, uses: bool) -> bool {
    if rt.is_null() {
        return false;
    }
    serde_json::from_str(text(words)).is_ok_and(|words| (*rt).register(words, uses))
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

    /// 実際のモデルで動く変換エンジン（モデルが無ければ、スキップではなく失敗にする）
    struct Real(*mut Engine);
    impl Real {
        fn new() -> Real {
            let models = std::env::var("MITSUKEY_MODELS").unwrap_or_else(|_| {
                format!("{}/Library/Application Support/Mitsukey/Models", std::env::var("HOME").unwrap())
            });
            let m = unsafe { mitsukey_engine_open(CString::new(format!("{models}/nano")).unwrap().as_ptr(), false, 1) };
            assert!(
                !m.is_null(),
                "モデルを開けません: {models}/nano。別の場所なら、環境変数 MITSUKEY_MODELS で渡してください"
            );
            Real(m)
        }
        fn texts(p: *mut c_char) -> Vec<String> {
            let v: Vec<Value> = serde_json::from_str(unsafe { text(p) }).unwrap();
            unsafe { mitsukey_engine_free_string(p) };
            v.iter().map(|r| r["words"].as_array().unwrap().iter().map(|w| w[0].as_str().unwrap()).collect()).collect()
        }
        fn all(&self, reading: &str, limit: u32) -> Vec<String> {
            let r = CString::new(reading).unwrap();
            Self::texts(unsafe { mitsukey_engine_convert(self.0, c"".as_ptr(), r.as_ptr(), false, limit) })
        }
        fn first(&self, reading: &str) -> String {
            self.all(reading, 1).remove(0)
        }
        fn list(&self, reading: &str) -> Vec<String> {
            let r = CString::new(reading).unwrap();
            Self::texts(unsafe { mitsukey_engine_candidates(self.0, c"".as_ptr(), r.as_ptr(), 60) })
        }
        fn set(&self, words: Value) -> bool {
            self.use_words(words, true)
        }
        fn use_words(&self, words: Value, uses: bool) -> bool {
            let w = CString::new(words.to_string()).unwrap();
            unsafe { mitsukey_engine_set_words(self.0, w.as_ptr(), uses) }
        }
        fn hints(&self, reading: &str) -> Vec<(String, String)> {
            let r = CString::new(reading).unwrap();
            let p = unsafe { mitsukey_engine_convert(self.0, c"".as_ptr(), r.as_ptr(), false, 5) };
            let v: Vec<Value> = serde_json::from_str(unsafe { text(p) }).unwrap();
            unsafe { mitsukey_engine_free_string(p) };
            v.iter()
                .filter_map(|r| {
                    Some((
                        r["kind"].as_str()?.into(),
                        r["words"].as_array()?.iter().map(|w| w[0].as_str().unwrap()).collect(),
                    ))
                })
                .collect()
        }
        /// words の例: 今日は/きょうは 帰館/きかん
        fn choose(&self, words: &str) {
            self.learn(words, true)
        }
        fn learn(&self, words: &str, chosen: bool) {
            let (mut reading, mut rows) = (String::new(), vec![]);
            for (s, r) in words.split(' ').map(|w| w.split_once('/').unwrap()) {
                let at = reading.chars().count();
                reading += r;
                rows.push(json!([s, at, reading.chars().count(), chosen]));
            }
            let (r, w) = (CString::new(reading).unwrap(), CString::new(json!(rows).to_string()).unwrap());
            assert!(unsafe { mitsukey_engine_learn(self.0, r.as_ptr(), w.as_ptr()) });
        }
    }
    impl Drop for Real {
        fn drop(&mut self) {
            unsafe { mitsukey_engine_close(self.0) }
        }
    }

    #[test]
    fn 途中に出さない登録語は候補の先頭にだけ出る() {
        let e = Real::new();
        let (address, long) = ("東京都千代田区\n一丁目", "あ".repeat(70));
        e.set(json!([
            ["よろ", "よろしくお願いします", false],
            ["よろ", "夜露死苦と書く人は少ない", false],
            ["じゅうしょです", address, true],
            ["ながいながいことばのよみ", long, true]
        ]));
        assert_eq!(e.list("よろ")[..2], ["よろしくお願いします", "夜露死苦と書く人は少ない"]);
        // 改行を含む語と65文字以上の語は、変換エンジンが受け付けないため同じ扱いになる
        assert_eq!(
            (e.list("じゅうしょです")[0].as_str(), e.list("ながいながいことばのよみ")[0].as_str()),
            (address, long.as_str())
        );
        for r in ["よろ", "じゅうしょです", "ながいながいことばのよみ"] {
            assert!(e.first(r) != e.list(r)[0]);
        }
        // 選んでも学習せず、次に入力したときも途中では出ない
        e.choose("よろしくお願いします/よろ");
        assert!(e.first("よろ") != "よろしくお願いします" && e.first("よろこび") == "喜び");
    }

    #[test]
    fn 点数に関係なく勧めるもの() {
        let e = Real::new();
        let of = |r: &str| e.hints(r).iter().map(|h| format!("{} {}", h.0, h.1)).collect::<Vec<_>>();
        // 候補にだけ出す登録語は、読みを入力し終えた時点で出す（句読点の後も可）
        e.set(json!([["よろ", "よろしくお願いします", false]]));
        assert_eq!(of("きょうはよろ"), ["registered 今日はよろしくお願いします"]);
        assert_eq!(of("きょうはよろ。"), ["registered 今日はよろしくお願いします。"]);
        assert!(of("よろこぶ").is_empty());
        // 手動で選んだ英語だけが対象で、カタカナで確定した後は spelling に変わる
        assert_eq!(of("こみっとして"), ["english commitして", "english Commitして"]);
        assert!(of("さーぶをうつ").is_empty() && ENGLISH.spellings("さーぶ")[0] == "serve");
        e.learn("コミット/こみっと し/し て/て", false);
        assert_eq!(
            (of("こみっとして")[0].as_str(), of("まーじして")[0].as_str()),
            ("spelling commitして", "english mergeして")
        );
        // 文末の句読点1つでは出さない
        assert_eq!(of("やじるし")[0], "symbol →");
        assert_eq!((of("・")[0].as_str(), of("そうです。。。")[0].as_str()), ("symbol …", "symbol そうです…"));
        for r in ["そうですか？", "そうです。", "うえ", "りんご・", "「"] {
            assert!(of(r).is_empty(), "{r} {:?}", of(r));
        }
        e.learn("矢印/やじるし", false);
        assert!(of("やじるし").is_empty());
    }

    #[test]
    fn つづりのまま打った英単語() {
        let m = Real::new();
        let of = |keys: &str| {
            let k = CString::new(keys).unwrap();
            Real::texts(unsafe { mitsukey_engine_convert(m.0, c"".as_ptr(), k.as_ptr(), true, 1) }).remove(0)
        };
        for (keys, want) in [
            // 一般の語は小文字、名前と略語は表の表記
            ("mergesuru", "mergeする"),
            ("reviewwo", "reviewを"),
            ("slackdeokuru", "Slackで送る"),
            ("prwodasu", "PRを出す"),
            // 後ろのかなとつながる語、日本語と同じ読みの語
            ("commitsuru", "commitする"),
            ("notionnomemowo", "Notionのメモを"),
            ("codewokaku", "codeを書く"),
            // 複数の英単語（間の「に」を数字にしない）
            ("githubnourlwoslackdeokuru", "GitHubのURLをSlackで送る"),
            ("claudenicodewokaitemorau", "Claudeにcodeを書いてもらう"),
            // 日本語を英単語にしない
            ("mainitikorewotukau", "毎日これを使う"),
            ("sitekudasai", "してください"),
            ("korewosimasita", "これをしました"),
        ] {
            assert_eq!(of(keys), want, "{keys}");
        }
    }

    #[test]
    fn 絵文字は語のすぐ後ろに出て_覚えない() {
        let e = Real::new();
        let at = |r: &str, s: &str| e.list(r).iter().position(|x| x == s);
        for (r, s) in [
            ("ごめん", "🙏"),
            ("ごめん", "🙇"),
            ("いのる", "🙏"),
            ("なく", "😭"),
            ("さくら", "🌸"),
            ("おつかれさまです", "🍵"),
        ] {
            assert!(at(r, s).is_some_and(|i| (3..9).contains(&i)), "{r} {s} {:?}", e.list(r));
        }
        assert!(at("てをふる", "👋").is_some() && at("てをふる", "🗝️").is_none());
        assert_eq!(e.list("！！！"), ["！！！", "❗❗❗", "!!!"]);
        assert_eq!(e.list("！？")[..3], ["！？", "❗❓", "⁉️"]);
        assert!(
            e.hints("すごい！！").iter().any(|h| h.0 == "marks" && h.1 == "すごい❗❗")
                && e.hints("すごい！").is_empty()
        );
        // ❤ と ❤️ の両方は並べない
        let l = e.list("はーと");
        assert!(l.contains(&"❤️".into()) && !l.contains(&"❤".into()));
        // 選んだ絵文字は次から2番目に出し、変換結果は変えない
        e.choose("🙏/ごめん");
        assert_eq!((e.first("ごめん"), e.list("ごめん")[1].as_str()), ("ごめん".into(), "🙏"));
        e.choose("🙇/ごめん");
        assert_eq!(
            (e.first("ごめん"), &e.list("ごめん")[1..3]),
            ("ごめん".into(), &["🙇".to_string(), "🙏".into()][..])
        );
        e.set(json!([["ごめん", "🙏", true]]));
        e.choose("🙏/ごめん");
        assert_eq!(e.list("ごめん")[0], "🙏");
    }

    #[test]
    fn 登録語を使わない間は_学習した分も効かず_使うと元に戻る() {
        let (e, plain) = (Real::new(), Real::new());
        let file = |e: &Real| unsafe { (*e.0).learned().file((*e.0).rt.engine.history()) };
        let words = json!([
            ["きかん", "帰館", true],
            ["よろ", "よろしくお願いします", false],
            ["ごめん", "🙇", true],
            ["mtky", "Mitsukey", true]
        ]);
        e.set(words.clone());
        for s in ["帰館/きかん", "今日/きょう は/は 帰館/きかん", "🙇/ごめん", "香園/こうえん"]
        {
            e.choose(s);
        }
        plain.choose("香園/こうえん");
        // 使用回数の端数は保存時に丸められるため、読み直した状態と比べる
        let dir = std::env::temp_dir().join(format!("mitsukey-parked-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let d = CString::new(dir.to_str().unwrap()).unwrap();
        let reload = |from: &Real, to: &Real| unsafe {
            assert!(mitsukey_engine_save_learning(from.0, d.as_ptr()));
            mitsukey_engine_load_learning(to.0, d.as_ptr());
        };
        reload(&e, &e);
        // 書きかけのファイルが 0644 で残っていても、保存後は 0600 になる
        let unfinished = dir.join("history.new");
        std::fs::write(&unfinished, "").unwrap();
        std::fs::set_permissions(&unfinished, std::fs::Permissions::from_mode(0o644)).unwrap();
        reload(&e, &e);
        assert_eq!(std::fs::metadata(dir.join("history.tsv")).unwrap().permissions().mode() & 0o777, 0o600);
        reload(&plain, &plain);
        // 登録語の使用回数は、一覧を再設定すると 0 に戻る
        e.set(words.clone());
        let (before, readings) = (file(&e), ["きかん", "きょうはきかん", "よろ", "ごめん", "こうえん"]);
        let seen = |e: &Real| readings.map(|r| (e.first(r), e.list(r), e.hints(r)));
        let was = seen(&e);
        assert!(was[0].0 == "帰館" && was[2].1[0] == "よろしくお願いします");
        // オフの間は、登録も学習もしていない状態と同じ
        assert!(e.use_words(words.clone(), false));
        assert_eq!(seen(&e), seen(&plain));
        assert!(file(&e).contains("帰館"), "消さずに持っておく");
        // オフのまま読み直しても同じ（辞書の読み込み前の空の一覧も含む）
        let next = Real::new();
        reload(&e, &next);
        for w in [json!([]), words.clone()] {
            next.use_words(w, false);
            assert_eq!(seen(&next), seen(&plain));
        }
        // オフの間に同じ表記を選んでも、保存ファイルは壊れない
        next.choose("帰館/きかん");
        assert_eq!(next.first("きかん"), "帰館");
        reload(&next, &next);
        assert!(!dir.join("history.broken").exists());
        // オンに戻すと復元する
        assert!(!e.use_words(words.clone(), false));
        for (n, e) in [&e, &next].into_iter().enumerate() {
            e.set(words.clone());
            assert_eq!(file(e), before, "{n}");
            assert_eq!(seen(e), was, "{n}");
        }
        // オフの間に辞書から削除した語は復元しない
        e.use_words(words, false);
        e.set(json!([["よろ", "よろしくお願いします", false]]));
        assert!(!file(&e).contains("帰館") && file(&e).contains("香園"));
        // オフの間に学習をリセットした場合も復元しない
        next.use_words(json!([["きかん", "帰館", true]]), false);
        unsafe { mitsukey_engine_clear_learning(next.0) };
        next.set(json!([["きかん", "帰館", true]]));
        assert!(!file(&next).contains("帰館"));
    }

    #[test]
    fn 一つだけ忘れて_元に戻せる() {
        let e = Real::new();
        let file = || unsafe { (*e.0).learned().file((*e.0).rt.engine.history()) };
        let c = |s: &str| CString::new(s).unwrap();
        let forget = |r: &str, s: &str| {
            let p = unsafe { mitsukey_engine_forget(e.0, c(r).as_ptr(), c(s).as_ptr()) };
            let rows = unsafe { text(p) }.to_owned();
            unsafe { mitsukey_engine_free_string(p) };
            rows
        };
        let restore = |rows: &str| unsafe { mitsukey_engine_restore(e.0, c(rows).as_ptr()) };
        let (first, list) = (e.first("きかん"), e.list("きかん"));
        assert!(first != "帰館" && forget("きかん", "帰館").is_empty());
        for s in ["帰館/きかん", "帰館/きかん の/の 予定/よてい", "次/つぎ の/の 帰館/きかん", "🙏/ごめん", "🙇/ごめん"]
        {
            e.choose(s);
        }
        e.learn("三/3 人/にん で/で 橋/はし を/を", false);
        let before = file();
        assert_eq!(e.first("きかん"), "帰館");
        assert!(before.matches("帰館").count() >= 3, "{before}");
        let rows = forget("きかん", "帰館");
        assert!(!rows.is_empty() && !file().contains("きかん\t帰館\t") && file().contains("はし\t橋"));
        assert_eq!((e.first("きかん"), e.list("きかん")), (first, list));
        assert!(restore(&rows) && file() == before && e.first("きかん") == "帰館");
        // 削除後に学習し直しても、二重にならない
        let rows = forget("きかん", "帰館");
        e.choose("帰館/きかん");
        assert!(restore(&rows) && file() == before);
        // 絵文字は並び順も復元する
        let rows = forget("ごめん", "🙇");
        assert_eq!(e.list("ごめん")[1], "🙏");
        assert!(restore(&rows) && file() == before && e.list("ごめん")[1..3] == ["🙇", "🙏"]);
        assert!(!restore("壊れた\t行\n") && file() == before);
    }

    #[test]
    fn 絵文字を切ると_登録したものだけが残る() {
        let e = Real::new();
        let faces = |r: &str| e.list(r).into_iter().filter(|s| emoji::is_emoji(s)).collect::<Vec<_>>();
        e.choose("🙏/ごめん");
        unsafe { mitsukey_engine_show_emoji(e.0, false) };
        for r in ["ごめん", "さくら", "はーと", "！！！", "！？"] {
            assert!(faces(r).is_empty() && !e.list(r).is_empty(), "{r} {:?}", faces(r));
        }
        assert!(e.hints("すごい！！").is_empty() && e.list("やじるし").contains(&"→".into()));
        e.set(json!([["ごめん", "🙇", true]]));
        assert_eq!(faces("ごめん"), ["🙇"]);
        // オフの間も選択は記憶し、オンに戻すと元の位置に出る
        e.set(json!([]));
        unsafe { mitsukey_engine_show_emoji(e.0, true) };
        assert_eq!(e.list("ごめん")[1], "🙏");
    }

    #[test]
    fn 選んだ登録語は先頭に出て_辞書から消すと忘れる() {
        let e = Real::new();
        let words = json!([["きかん", "帰館", true], ["きかん", "気管", true]]);
        assert!(!e.set(words.clone()));
        for s in ["帰館", "気管"] {
            e.choose(&format!("{s}/きかん"));
            assert_eq!((e.first("きかん").as_str(), e.list("きかん")[0].as_str()), (s, s));
        }
        // 同じ一覧を再設定しても、学習は消えない
        assert!(!e.set(words) && e.first("きかん") == "気管");
        // 前の文節と一緒に選んだ場合も、削除後に残らない
        e.choose("今日/きょう は/は 帰館/きかん");
        assert_eq!(e.first("きょうはきかん"), "今日は帰館");
        assert!(e.set(json!([])));
        for r in ["きかん", "きょうはきかん"] {
            assert!(!e.first(r).contains("帰館") && !e.first(r).contains("気管"), "{r} {}", e.first(r));
        }
        // 登録していない語の学習は、辞書が変わっても消えない
        e.choose("香園/こうえん");
        assert!(!e.set(json!([])) && e.first("こうえん") == "香園");
    }

    #[test]
    fn 選び直した後も_ほかの表記が候補に残る() {
        let e = Real::new();
        for (chosen, reading, others) in [
            ("箸/はし を/を", "はしを", ["橋を", "端を"]),
            ("着い/つい た/た", "ついた", ["付いた", "ついた"]),
            ("機関/きかん の/の", "きかんの", ["期間の", "器官の"]),
            ("イリス/いりす 側/かわ は/は", "いりすかわは", ["イリス川は", "イリス河は"]),
        ] {
            let usual = e.list(reading).remove(0);
            e.choose(chosen);
            let (list, surface) =
                (e.list(reading), chosen.split(' ').map(|w| w.split('/').next().unwrap()).collect::<String>());
            // 2番目は、学習前に1番目だった表記
            assert_eq!(list[..2], [surface, usual], "{list:?}");
            assert!(others.iter().all(|s| list.iter().any(|l| l == s)), "{list:?}");
        }
    }

    #[test]
    fn 使わない形は_文全体の案に入らない() {
        let e = Real::new();
        let list = e.all("あそぶよていですがごごからあめがふるらしいのではやめにかえろうとおもっています", 5);
        assert!(list[0].ends_with("思っています") && !list.iter().any(|t| t.ends_with("マス")), "{list:?}");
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
