//! 登録語（ユーザ辞書の語と内蔵の語）の設定と、その学習の退避
use crate::{Engine, emoji, table};
use mitsume_core::history::History;
use mitsume_core::user_lexicon::{Entry, Kind, UserLexicon};
use std::collections::HashSet;
use std::path::Path;

/// 内蔵の語と英字の登録語に最初から与える使用回数（登録語の強さは ln(1 + 使用回数)）
const STRONG: u32 = 11;

impl Engine {
    /// words は (読み, 表記, 入力途中の変換にも出すか)、戻り値は学習を変更したか
    /// uses が false の間、登録語の学習は消さずに退避する
    pub fn register(&mut self, words: Vec<(String, String, bool)>, uses: bool) -> bool {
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
    pub fn put_back(&mut self, rows: &str) -> bool {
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
}
