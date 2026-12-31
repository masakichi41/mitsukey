//! Swift から呼ぶ C API（結果は JSON。宣言は Sources/CMitsukeyNative/include/CMitsukeyNative.h）
//!
//! # Safety
//! `mitsukey_engine_*` に渡すポインタは、どの関数でも次の条件を満たすこと
//! - エンジンは、`mitsukey_engine_open` が返してまだ閉じていないものか NULL
//! - 文字列は、NUL で終わり、呼び出しの間は変更されないものか NULL
//! - 同じエンジンを複数のスレッドから同時に呼ばない
// 上の条件は全関数に共通のため、関数ごとには書かない
#![allow(clippy::missing_safety_doc)]
use crate::learned::Learned;
use crate::rows::Words;
use crate::{
    ENGLISH, Engine, GLOSSES, SYMBOLS, candidates, converted, emoji, is_symbols, kana, remove_glosses, spelling,
};
use mitsume_core::engine::{FILTER, SPELLING, TYPED_LIKE};
use mitsume_core::history::{Committed, History, HistoryScoring};
use mitsume_core::signs::Version;
use mitsume_core::style::{HALF, Style, UNSET};
use mitsume_core::user_lexicon::Scoring;
use mitsume_ggml::{DeviceMode, GgmlRuntime, RuntimeOptions};
use serde_json::{Value, json};
use std::collections::{HashMap, HashSet};
use std::ffi::{CStr, CString, c_char};
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::Path;
use std::sync::{Arc, LazyLock, Mutex};

pub unsafe fn text<'a>(p: *const c_char) -> &'a str {
    if p.is_null() { "" } else { CStr::from_ptr(p).to_str().unwrap_or("") }
}

fn give(v: Value) -> *mut c_char {
    CString::new(v.to_string()).map(CString::into_raw).unwrap_or(std::ptr::null_mut())
}

/// Rust の panic を Swift 側に伝播させない（panic したら failed を返す）
/// extern "C" の外まで届くと、変換エンジンのプロセスごと異常終了する
fn caught<T>(failed: T, f: impl FnOnce() -> T) -> T {
    catch_unwind(AssertUnwindSafe(f)).unwrap_or(failed)
}

/// 結果を JSON の文字列で返す（失敗と panic は NULL）
fn guarded(f: impl FnOnce() -> Result<Value, String>) -> *mut c_char {
    caught(std::ptr::null_mut(), || match f() {
        Ok(v) => give(v),
        Err(e) => {
            eprintln!("mitsukey-engine: {e}");
            std::ptr::null_mut()
        }
    })
}

/// threads は 0 なら自動
#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_open(model_dir: *const c_char, gpu: bool, threads: i32) -> *mut Engine {
    let dir = text(model_dir).to_owned();
    catch_unwind(move || {
        let o = RuntimeOptions {
            n_threads: threads,
            device: if gpu { DeviceMode::Gpu } else { DeviceMode::Cpu },
            ..Default::default()
        };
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
        caught((), || drop(Box::from_raw(rt)));
    }
}

#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_free_string(p: *mut c_char) {
    if !p.is_null() {
        caught((), || drop(CString::from_raw(p)));
    }
}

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
        let mut out: Vec<(f32, Words)> = vec![];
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

/// 戻り値は candidates::list と同じ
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
    guarded(|| candidates::list(rt, context, reading, limit))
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
    // panic も読めなかったものとして扱う（ファイルを残すと、起動のたびに同じ場所で止まる）
    let loaded = caught(Err("読み込み中に異常終了しました".to_string()), || {
        let mut h = History::load(&path).map_err(|e| e.to_string())?;
        GLOSSES.iter().for_each(|(r, s)| {
            h.forget(r, s);
        });
        *rt.learned() = Learned::new(&h, &std::fs::read_to_string(&path).unwrap_or_default());
        rt.engine.set_history(h);
        Ok(())
    });
    if let Err(e) = loaded {
        eprintln!("mitsukey-engine: 学習を読めません {}: {e}", path.display());
        let _ = std::fs::rename(&path, path.with_extension("broken"));
    }
}

#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_save_learning(rt: *mut Engine, dir: *const c_char) -> bool {
    if rt.is_null() {
        return false;
    }
    // 書き込み中にクラッシュしても元の内容が残るよう、別名で書いてから置き換える
    let (rt, path) = (&*rt, Path::new(text(dir)).join("history.tsv"));
    caught(false, || {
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
    })
}

#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_clear_learning(rt: *mut Engine) {
    if rt.is_null() {
        return;
    }
    let rt = &mut *rt;
    caught((), || {
        rt.engine.history_mut().clear();
        let parked = rt.learned().parked.take().map(|_| String::new());
        *rt.learned() = Learned::default();
        rt.learned().parked = parked;
    })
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
    caught(std::ptr::null_mut(), || {
        rt.engine.history_mut().forget(reading, surface);
        let rows = rt.learned().take(reading, surface);
        CString::new(rows).map(CString::into_raw).unwrap_or(std::ptr::null_mut())
    })
}

#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_restore(rt: *mut Engine, rows: *const c_char) -> bool {
    if rt.is_null() {
        return false;
    }
    caught(false, || (*rt).put_back(text(rows)))
}

#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_show_emoji(rt: *mut Engine, on: bool) {
    if !rt.is_null() {
        caught((), || (*rt).shows_emoji = on);
    }
}

/// words: [[読み, 表記, 入力途中の変換にも出すか]...]、戻り値: 学習を変更し、保存が必要か
#[no_mangle]
pub unsafe extern "C" fn mitsukey_engine_set_words(rt: *mut Engine, words: *const c_char, uses: bool) -> bool {
    if rt.is_null() {
        return false;
    }
    caught(false, || serde_json::from_str(text(words)).is_ok_and(|words| (*rt).register(words, uses)))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 途中で止まっても外には出さず_失敗の値を返す() {
        assert_eq!((caught(0, || 1), caught(0, || panic!("テスト用の panic"))), (1, 0));
        assert!(guarded(|| panic!("テスト用の panic")).is_null());
        assert!(guarded(|| Err("テスト用の失敗".into())).is_null());
    }
}
