//! 確定した語を前後の読みと一緒に記録し、同じ読みの変換で加点する
//! 数の書き方（3人と三人）と、辞書に無い語の候補への追加は mitsume_core::history に任せる
use mitsume_core::history::{Class, FORMAT, History};
use mitsume_core::lexicon::Edge;
use std::collections::HashMap;
use std::time::{SystemTime, UNIX_EPOCH};

/// 前後の読みを比べる文字数（文の端は ^ と $）
const CONTEXT_CHARS: usize = 3;
const CAPACITY: usize = 10_000;
/// 1つの表記に残す Place の上限
const PLACES: usize = 8;
/// 保存ファイルの行頭（「#」で始まる行は、Mitsume の履歴としては無視される）
const PLACE: &str = "#前後";
const FACES: &str = "#絵文字";
/// 旧バージョンが FACES の行を読めるよう、選択時刻は別の行に分ける
const FACE_TIMES: &str = "#絵文字の時刻";
/// 登録語がオフの間に退避した学習（空でも退避中と分かるよう、行頭だけの行も書く）
const PARKED: &str = "#使わない登録語";
const WEIGHT: f32 = 3.0;
/// 前後の読みが一致する場合の倍率
const SAME_PHRASE: f32 = 8.0;
/// 加点が半減する日数（人名のような使用頻度の低い語も残るよう、長めにする）
const HALF_LIFE: f32 = 180.0;

struct Item {
    surface: String,
    /// 使用回数（同じ読みを選び直すたびに1割減る）
    uses: f32,
    /// 候補から選び直した回数
    chosen: u32,
    /// 末尾は最後に確定した箇所、それより前は選び直した箇所
    /// 末尾だけにすると、同じ語を別の文で選び直したときに、前の文が元に戻る
    places: Vec<Place>,
}

/// 確定した時刻（秒）と、前後の読み
struct Place {
    last: u64,
    left: String,
    right: String,
    chosen: bool,
}

/// last は選択時刻（秒、旧バージョンのデータは 0）
#[derive(Clone)]
struct Face {
    text: String,
    last: u64,
}

#[derive(Default)]
pub struct Learned {
    items: HashMap<String, Vec<Item>>,
    /// 選んだ絵文字（「ごめん」が毎回 🙏 にならないよう、変換の点数には使わない）
    faces: HashMap<String, Vec<Face>>,
    longest: usize,
    newest: u64,
    /// 登録語がオフの間に退避した学習（take が返す行の形式）
    pub parked: Option<String>,
    /// 候補の一覧を集める間だけ true にして、加点を止める
    pub bonus_paused: bool,
}

fn before(reading: &[char], at: usize) -> impl Iterator<Item = char> + '_ {
    (1..=CONTEXT_CHARS).map_while(move |k| if k <= at { Some(reading[at - k]) } else { (k == at + 1).then_some('^') })
}

fn after(reading: &[char], at: usize) -> impl Iterator<Item = char> + '_ {
    (0..CONTEXT_CHARS).map_while(move |k| reading.get(at + k).copied().or((at + k == reading.len()).then_some('$')))
}

impl Place {
    /// 前後の読みの一致した文字数
    fn around(&self, reading: &[char], start: usize, end: usize) -> (usize, usize) {
        let same = |a: &mut dyn Iterator<Item = char>, b: &mut dyn Iterator<Item = char>| {
            a.zip(b).take_while(|(x, y)| x == y).count()
        };
        (
            same(&mut before(reading, start), &mut self.left.chars().rev()),
            same(&mut after(reading, end), &mut self.right.chars()),
        )
    }

    /// 前後の読みの一致度（0〜1）
    fn likeness(&self, reading: &[char], start: usize, end: usize) -> f32 {
        let (l, r) = self.around(reading, start, end);
        (l as f32 / self.left.chars().count().max(1) as f32 + r as f32 / self.right.chars().count().max(1) as f32) / 2.0
    }
}

impl Item {
    fn last(&self) -> u64 {
        self.places.last().map_or(0, |p| p.last)
    }

    /// 古い箇所は完全一致だけを見る（部分一致も含めると、表記の揺れを拾って精度が下がる）
    fn likeness(&self, reading: &[char], start: usize, end: usize) -> (f32, u64) {
        let Some((newest, older)) = self.places.split_last() else { return (0.0, 0) };
        let now = newest.likeness(reading, start, end);
        if now == 1.0 {
            return (now, newest.last);
        }
        older
            .iter()
            .rev()
            .find(|p| p.likeness(reading, start, end) == 1.0)
            .map_or((now, newest.last), |p| (1.0, p.last))
    }

    /// Mitsume の履歴と同じ形式（回数の欄には uses を書く）
    fn rows(&self, r: &str) -> Option<String> {
        let (uses, (newest, older)) = (self.uses.ceil() as u32, self.places.split_last()?);
        let row = format!(
            "{r}\t{}\t{}\t{uses}\t{}\t{}\t{}\t{}\n",
            self.surface,
            Class::of(&self.surface).name(),
            self.chosen.min(uses),
            newest.last,
            newest.left,
            newest.right
        );
        Some(older.iter().fold(row, |out, p| {
            out + &format!("{PLACE}\t{r}\t{}\t{}\t{}\t{}\n", self.surface, p.last, p.left, p.right)
        }))
    }

    fn put(&mut self, mut place: Place) {
        self.places.retain(|p| {
            let same = (&p.left, &p.right) == (&place.left, &place.right);
            place.chosen |= same && p.chosen;
            !same && p.chosen
        });
        self.places.push(place);
        if self.places.len() > PLACES {
            self.places.remove(0);
        }
    }

    fn strength(&self, now: u64) -> f32 {
        // 選び直さずに使った漢字を推すと、入力途中の短い語が上がる（「確認」の途中の「書くに」）
        // かなで書く癖は推す
        let most = if Class::of(&self.surface) == Class::Kana { 1.5 } else { 0.3 };
        let kept = (self.uses - self.chosen as f32).clamp(0.0, most);
        let days = now.saturating_sub(self.last()) as f32 / 86_400.0;
        (1.0 + (self.chosen as f32 + kept).min(7.0)).ln() * 0.5f32.powf(days / HALF_LIFE)
    }
}

/// start〜end の表記が surface になる、最少の辺の並び
fn spelled(edges: &[Edge], starts: &[Vec<usize>], start: usize, end: usize, surface: &str) -> Option<Vec<usize>> {
    // (読みの位置, 表記の位置, 前の番号, 辺)
    let mut found = vec![(start, 0, 0, 0)];
    let mut head = 0;
    while let Some(&(at, written, ..)) = found.get(head) {
        if (at, written) == (end, surface.len()) {
            let mut path = vec![];
            while head > 0 {
                path.push(found[head].3);
                head = found[head].2;
            }
            return Some(path);
        }
        for &e in &starts[at] {
            let (to, next) = (edges[e].end as usize, written + edges[e].surface.len());
            let fits = to <= end && to > at && surface[written..].starts_with(edges[e].surface.as_str());
            if fits && !found.iter().any(|f| (f.0, f.1) == (to, next)) {
                found.push((to, next, head, e));
            }
        }
        head += 1;
    }
    None
}

impl Learned {
    /// history は、file を Mitsume が読み込んだもの
    pub fn new(history: &History, file: &str) -> Learned {
        let mut learned = Learned::default();
        for i in history.items() {
            learned.add(
                &i.reading,
                Item {
                    surface: i.surface.clone(),
                    uses: i.count as f32,
                    chosen: i.chosen,
                    places: vec![Place {
                        last: i.last,
                        left: i.left.clone(),
                        right: i.right.clone(),
                        chosen: i.chosen > 0,
                    }],
                },
            );
        }
        for line in file.lines() {
            if let Some(row) = line.strip_prefix(PARKED) {
                let parked = learned.parked.get_or_insert_default();
                if let Some(row) = row.strip_prefix('\t') {
                    parked.push_str(row);
                    parked.push('\n');
                }
                continue;
            }
            match line.split('\t').collect::<Vec<_>>()[..] {
                [FACES, reading, faces] => {
                    learned
                        .faces
                        .insert(reading.into(), faces.split(' ').map(|f| Face { text: f.into(), last: 0 }).collect());
                }
                [FACE_TIMES, reading, times] => {
                    for (f, t) in learned.faces.get_mut(reading).into_iter().flatten().zip(times.split(' ')) {
                        f.last = t.parse().unwrap_or(0);
                    }
                }
                _ => {}
            }
            let [PLACE, reading, surface, last, left, right] = line.split('\t').collect::<Vec<_>>()[..] else {
                continue;
            };
            let (Some(all), Ok(last)) = (learned.items.get_mut(reading), last.parse()) else { continue };
            // 末尾は最後に確定した箇所なので、その手前に入れる
            if let Some(x) = all.iter_mut().find(|x| x.surface == surface).filter(|x| x.places.len() < PLACES) {
                x.places
                    .insert(x.places.len() - 1, Place { last, left: left.into(), right: right.into(), chosen: true });
            }
        }
        learned
    }

    fn add(&mut self, reading: &str, item: Item) {
        self.longest = self.longest.max(reading.chars().count());
        self.newest = self.newest.max(item.last());
        self.items.entry(reading.into()).or_default().push(item);
    }

    /// 次の確定の時刻（同じ秒に続けて確定しても重複させない）
    pub fn next(&self) -> u64 {
        clock().max(self.newest + 1)
    }

    /// Mitsume の履歴が now に記録した語を、こちらにも記録する
    pub fn commit(&mut self, history: &History, now: u64, chosen: impl Fn(&str, &str) -> bool) {
        for i in history.items().iter().filter(|i| i.last == now) {
            let chosen = chosen(&i.reading, &i.surface);
            let all = self.items.entry(i.reading.clone()).or_default();
            if chosen {
                for x in all.iter_mut() {
                    x.uses *= 0.9;
                    if x.surface != i.surface {
                        x.chosen /= 2;
                    }
                }
                all.retain(|x| x.uses > 0.05);
            }
            let place = Place { last: now, left: i.left.clone(), right: i.right.clone(), chosen };
            match all.iter_mut().find(|x| x.surface == i.surface) {
                Some(x) => {
                    x.uses += 1.0;
                    x.chosen += chosen as u32;
                    x.put(place);
                }
                None => self.add(
                    &i.reading,
                    Item { surface: i.surface.clone(), uses: 1.0, chosen: chosen as u32, places: vec![place] },
                ),
            }
        }
        self.newest = self.newest.max(now);
    }

    /// 読みの一部に、学習した語を含むか
    pub fn knows(&self, reading: &str) -> bool {
        let at: Vec<usize> = reading.char_indices().map(|c| c.0).chain([reading.len()]).collect();
        (0..at.len()).any(|s| {
            (s + 1..at.len().min(s + self.longest + 1)).any(|e| self.items.contains_key(&reading[at[s]..at[e]]))
        })
    }

    /// 前後の読みが同じなら最後に確定した表記を、それ以外は使用割合の高い表記を推す
    pub fn bonus(&self, reading: &str, edges: &[Edge], out: &mut [f32]) {
        if self.items.is_empty() || self.bonus_paused {
            return;
        }
        let (now, chars) = (clock(), reading.chars().collect::<Vec<_>>());
        let offsets: Vec<usize> = reading.char_indices().map(|c| c.0).chain([reading.len()]).collect();
        let mut starts = vec![vec![]; chars.len() + 1];
        for (i, e) in edges.iter().enumerate() {
            if let Some(s) = starts.get_mut(e.start as usize) {
                s.push(i);
            }
        }
        for start in 0..chars.len() {
            for end in start + 1..=chars.len().min(start + self.longest) {
                let Some(all) = self.items.get(&reading[offsets[start]..offsets[end]]) else { continue };
                let total: f32 = all.iter().map(|x| x.uses).sum();
                let likeness: Vec<(f32, u64)> = all.iter().map(|x| x.likeness(&chars, start, end)).collect();
                let here = (0..all.len())
                    .max_by(|&a, &b| likeness[a].0.total_cmp(&likeness[b].0).then(likeness[a].1.cmp(&likeness[b].1)));
                for (i, x) in all.iter().enumerate() {
                    let (l, r) = x.places.last().map_or((0, 0), |p| p.around(&chars, start, end));
                    // 使用割合が5割以下なら推さず、8割で最大
                    // 2文字以下の読みは、別の語の一部にも現れるため弱める
                    let habit = ((x.uses / total - 0.5) / 0.3).clamp(0.0, 1.0)
                        * (1.0 + (l + r) as f32 / 2.0)
                        * if end - start <= 2 { 0.5 } else { 1.0 };
                    let same = if here == Some(i) { SAME_PHRASE * likeness[i].0.powi(6) } else { 0.0 };
                    if habit + same == 0.0 {
                        continue;
                    }
                    let add = WEIGHT * x.strength(now) * (habit + same);
                    for e in spelled(edges, &starts, start, end, &x.surface).into_iter().flatten() {
                        out[e] += add * (edges[e].end - edges[e].start) as f32 / (end - start) as f32;
                    }
                }
            }
        }
    }

    pub fn picked(&self, reading: &str) -> Vec<String> {
        let mut all: Vec<&Item> = self.items.get(reading).into_iter().flatten().filter(|x| x.chosen > 0).collect();
        all.sort_by_key(|x| std::cmp::Reverse(x.last()));
        all.iter().map(|x| x.surface.clone()).collect()
    }

    pub fn choose_face(&mut self, reading: &str, face: &str, now: u64) {
        let all = self.faces.entry(reading.into()).or_default();
        all.retain(|f| f.text != face);
        all.insert(0, Face { text: face.into(), last: now });
        all.truncate(2);
    }

    pub fn faces(&self, reading: &str) -> Vec<String> {
        self.faces.get(reading).into_iter().flatten().map(|f| f.text.clone()).collect()
    }

    /// 旧バージョンが通常の語として学習した絵文字を、faces に移す
    pub fn split_faces(&mut self, history: &mut History, is_face: impl Fn(&str, &str) -> bool) -> usize {
        let mut found: Vec<(u64, String, String)> = self
            .items
            .iter()
            .flat_map(|(r, all)| {
                all.iter().filter(|x| is_face(r, &x.surface)).map(move |x| (x.last(), r.clone(), x.surface.clone()))
            })
            .collect();
        found.sort();
        for (t, r, s) in &found {
            self.forget(r, s);
            history.forget(r, s);
            self.choose_face(r, s, *t);
        }
        found.len()
    }

    pub fn has(&self, reading: &str, surface: Option<&str>) -> bool {
        self.items.get(reading).is_some_and(|all| all.iter().any(|x| surface.is_none_or(|s| x.surface == s)))
    }

    /// 学習から削除し、restore で元に戻せる行（保存ファイルと同じ形式）を返す
    pub fn take(&mut self, reading: &str, surface: &str) -> String {
        let mut rows = String::new();
        if let Some(x) = self.items.get(reading).and_then(|all| all.iter().find(|x| x.surface == surface)) {
            rows += &x.rows(reading).unwrap_or_default();
        }
        self.forget(reading, surface);
        if self.faces.get(reading).is_some_and(|all| all.iter().any(|f| f.text == surface)) {
            // 並び順も復元できるよう、その読みの絵文字をすべて返す
            rows += &face_rows(reading, &self.faces[reading]);
            let all = self.faces.get_mut(reading).unwrap();
            all.retain(|f| f.text != surface);
            if all.is_empty() {
                self.faces.remove(reading);
            }
        }
        rows
    }

    /// 削除後に学習し直した語も、削除前の内容に戻す（history は rows を Mitsume が読み込んだもの）
    pub fn restore(&mut self, history: &History, rows: &str) {
        let old = Learned::new(history, rows);
        for (r, all) in old.items {
            for x in all {
                self.forget(&r, &x.surface);
                self.add(&r, x);
            }
        }
        for (r, mut all) in old.faces {
            let newer = self.faces.remove(&r).unwrap_or_default();
            all.extend(newer.into_iter().filter(|n| all.iter().all(|f| f.text != n.text)).collect::<Vec<_>>());
            all.truncate(2);
            self.faces.insert(r, all);
        }
    }

    pub fn forget(&mut self, reading: &str, surface: &str) -> bool {
        let Some(all) = self.items.get_mut(reading) else { return false };
        let n = all.len();
        all.retain(|x| x.surface != surface);
        let done = all.len() < n;
        if all.is_empty() {
            self.items.remove(reading);
        }
        done
    }

    pub fn file(&self, history: &History) -> String {
        let mut all: Vec<(&String, &Item)> =
            self.items.iter().flat_map(|(r, all)| all.iter().map(move |x| (r, x))).collect();
        all.sort_by_key(|(r, x)| (x.last(), *r, &x.surface));
        let words = all[all.len().saturating_sub(CAPACITY)..].iter().filter_map(|(r, x)| x.rows(r));
        let numbers = history
            .numbers()
            .iter()
            .map(|n| format!("\t{}\t数字:{}\t{}\t{}\t{}\t\t\n", n.counter, n.format.name(), n.count, n.chosen, n.last));
        let mut faces: Vec<_> = self.faces.iter().map(|(r, f)| face_rows(r, f)).collect();
        faces.sort();
        let parked = self.parked.iter().flat_map(|rows| {
            std::iter::once(format!("{PARKED}\n")).chain(rows.lines().map(|l| format!("{PARKED}\t{l}\n")))
        });
        std::iter::once(format!("{FORMAT}\n")).chain(words).chain(numbers).chain(faces).chain(parked).collect()
    }
}

fn face_rows(reading: &str, all: &[Face]) -> String {
    let join = |f: &dyn Fn(&Face) -> String| all.iter().map(f).collect::<Vec<_>>().join(" ");
    format!(
        "{FACES}\t{reading}\t{}\n{FACE_TIMES}\t{reading}\t{}\n",
        join(&|f| f.text.clone()),
        join(&|f| f.last.to_string())
    )
}

fn clock() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs())
}

#[cfg(test)]
mod tests {
    use super::*;
    use mitsume_core::history::Committed;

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

    /// reading に含まれる「はし」を surface で確定する
    fn commit(learned: &mut Learned, history: &mut History, reading: &str, surface: &str, chosen: bool) {
        let start = reading.chars().take_while(|c| *c != 'は').count();
        let now = learned.next();
        history
            .commit(reading, &[Committed { start, end: start + 2, surface: surface.into(), chosen }], now, |_, _| false)
            .unwrap();
        learned.commit(history, now, |_, _| chosen);
    }

    fn bonus(learned: &Learned, reading: &str) -> [f32; 2] {
        let start = reading.chars().take_while(|c| *c != 'は').count() as u16;
        let mut out = [0.0; 2];
        learned.bonus(reading, &[edge(start, start + 2, "橋"), edge(start, start + 2, "箸")], &mut out);
        out
    }

    #[test]
    fn 同じ文では選び直した表記がすぐ勝つ() {
        let (mut l, mut h) = (Learned::default(), History::new());
        for r in ["ながいはしがある", "このはしは", "あのはしに", "はしのうえ"] {
            commit(&mut l, &mut h, r, "橋", false);
        }
        commit(&mut l, &mut h, "はしをつかう", "箸", true);
        let [bridge, sticks] = bonus(&l, "はしをつかう");
        assert!(sticks > bridge + 10.0, "{bridge} {sticks}");
        // 普段は「橋」なので、ほかの文までは変えない
        let [bridge, sticks] = bonus(&l, "あたらしいはしだ");
        assert!(sticks == 0.0 && bridge > 0.0, "{bridge} {sticks}");
    }

    #[test]
    fn 選んだ絵文字は_変換には使わず_ファイルに残る() {
        let (mut l, mut h) = (Learned::default(), History::new());
        // 旧バージョンは、絵文字も通常の語として学習していた
        commit(&mut l, &mut h, "はしをわたる", "橋", true);
        commit(&mut l, &mut h, "はしをわたる", "🌉", true);
        assert_eq!(l.split_faces(&mut h, |_, s| s == "🌉"), 1);
        assert!(!l.has("はし", Some("🌉")) && l.has("はし", Some("橋")) && !l.file(&h).contains("\t🌉\t"));
        for (t, f) in ["🥢", "🌁", "🥢"].into_iter().enumerate() {
            l.choose_face("はし", f, t as u64 + 1);
        }
        assert_eq!(l.faces("はし"), ["🥢", "🌁"]);
        let file = l.file(&h);
        let read = Learned::new(&History::parse(&file, std::path::Path::new("")).unwrap(), &file);
        assert!(read.faces("はし") == ["🥢", "🌁"] && read.file(&h) == file);
    }

    #[test]
    fn 別の文で選び直しても_前の文は戻らない() {
        let (mut l, mut h) = (Learned::default(), History::new());
        for _ in 0..8 {
            commit(&mut l, &mut h, "はしでたべる", "箸", false);
        }
        let texts = ["はしをつかう", "はしをもつ", "はしがある"];
        for r in texts {
            commit(&mut l, &mut h, r, "橋", true);
        }
        for r in texts {
            let [bridge, sticks] = bonus(&l, r);
            assert!(bridge > sticks + 10.0, "{r} {bridge} {sticks}");
        }
        let [bridge, sticks] = bonus(&l, "はしでたべる");
        assert!(sticks > bridge, "{bridge} {sticks}");
    }

    #[test]
    fn 選び直すうちに_ほかの文でも効くようになる() {
        let (mut l, mut h) = (Learned::default(), History::new());
        commit(&mut l, &mut h, "このはしは", "橋", false);
        for r in ["はしをつかう", "はしでたべる", "はしがない"] {
            commit(&mut l, &mut h, r, "箸", true);
        }
        let [bridge, sticks] = bonus(&l, "あたらしいはしだ");
        assert!(bridge == 0.0 && sticks > 1.0, "{bridge} {sticks}");
        assert_eq!(l.picked("はし"), ["箸"]);
    }

    #[test]
    fn 保存して読み直しても同じ表記を推す() {
        let (mut l, mut h) = (Learned::default(), History::new());
        commit(&mut l, &mut h, "このはしは", "橋", false);
        for _ in 0..3 {
            commit(&mut l, &mut h, "はしをつかう", "箸", true);
        }
        commit(&mut l, &mut h, "はしでたべる", "箸", true);
        let file = l.file(&h);
        let again = Learned::new(&History::parse(&file, std::path::Path::new("")).unwrap(), &file);
        // 1行目は形式名、「箸」は確定した箇所が2つ
        assert_eq!((file.lines().count(), file.matches(PLACE).count()), (4, 1));
        assert_eq!(again.file(&h), file);
        // uses は切り上げて保存するため、点数ではなく順位を比べる
        for r in ["はしをつかう", "このはしは", "はしでたべる", "はしだ"] {
            let (a, b) = (bonus(&l, r), bonus(&again, r));
            assert_eq!(a[0] > a[1], b[0] > b[1], "{r} {a:?} {b:?}");
        }
    }

    #[test]
    fn 覚えた語を含む読みが分かる() {
        let (mut l, mut h) = (Learned::default(), History::new());
        assert!(!l.knows("はしを"));
        commit(&mut l, &mut h, "このはしは", "橋", true);
        assert!(l.knows("はし") && l.knows("ながいはしを") && !l.knows("はな") && !l.knows(""));
    }

    #[test]
    fn 二つの辺でつづる語にも効く() {
        let edges = [edge(0, 1, "ハ"), edge(1, 2, "シ"), edge(0, 2, "橋")];
        let starts = vec![vec![0, 2], vec![1], vec![]];
        assert_eq!(spelled(&edges, &starts, 0, 2, "ハシ"), Some(vec![1, 0]));
        assert_eq!(spelled(&edges, &starts, 0, 2, "端"), None);
    }
}
