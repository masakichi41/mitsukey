//! 実際のモデルで動かすテスト（モデルが無ければ、スキップではなく失敗にする）
//! モデルなしで実行するときは、cargo test に `-- --skip tests::real::` を付けて除く
use crate::ffi::*;
use crate::{ENGLISH, Engine, emoji};
use serde_json::{Value, json};
use std::ffi::{CString, c_char};
use std::os::unix::fs::PermissionsExt;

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
        e.hints("すごい！！").iter().any(|h| h.0 == "marks" && h.1 == "すごい❗❗") && e.hints("すごい！").is_empty()
    );
    // ❤ と ❤️ の両方は並べない
    let l = e.list("はーと");
    assert!(l.contains(&"❤️".into()) && !l.contains(&"❤".into()));
    // 選んだ絵文字は次から2番目に出し、変換結果は変えない
    e.choose("🙏/ごめん");
    assert_eq!((e.first("ごめん"), e.list("ごめん")[1].as_str()), ("ごめん".into(), "🙏"));
    e.choose("🙇/ごめん");
    assert_eq!((e.first("ごめん"), &e.list("ごめん")[1..3]), ("ごめん".into(), &["🙇".to_string(), "🙏".into()][..]));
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
