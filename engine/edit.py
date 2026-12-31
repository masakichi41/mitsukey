"""mitsume-engine のソースを書き換える（使い方: edit.py <mitsume-engine のフォルダ>）

前後の行が変わっただけで適用できなくなる patch は使わず、1か所ずつ置き換える
元の文字列がちょうど1か所に無ければ、書き換えずに失敗で終わる
"""
import os, sys

CORE, GGML, LM, CPU = 'crates/mitsume-core/src/engine.rs', 'crates/mitsume-ggml/src/lib.rs', 'crates/mitsume-ggml/cpp/ggml_charlm.cpp', 'third_party/ggml/src/ggml-cpu/ggml-cpu.c'
CMAKE, BRACKETS = 'crates/mitsume-ggml/cpp/CMakeLists.txt', 'crates/mitsume-core/src/brackets.rs'
ENGLISH = 'crates/mitsume-core/src/english.rs'
DIRECT, KEYS, HIDE, LEARN, SLEEP, CASE, TYPING = '言語モデルを engine/src/lm.rs から直接使う', 'ローマ字のままの変換で、各語に対応するキー入力の範囲を取得する', '辞書の一部の語を候補から除く', '学習した表記に加点する（engine/src/learned.rs）', '待機中のスレッドをスリープさせる', '英単語の大文字と小文字を選ぶ（engine/src/spelling.rs）', 'つづりが英語らしい単語に加点する（engine/src/spelling.rs）'
# (ファイル, 元の文字列, 置き換え後, 理由)
EDITS = [
    (GGML, '\nenum LmHolder {', '\npub enum LmHolder {', DIRECT),
    (GGML, '\n    lm: LmHolder,\n', '\n    pub lm: LmHolder,\n', DIRECT),
    (GGML, '\n    lm_cache: ForwardDagCache,\n', '\n    pub lm_cache: ForwardDagCache,\n', DIRECT),
    (CORE, '\n    reading_positions: Vec<(usize, usize)>,\n', '\n    reading_positions: Vec<(usize, usize)>,\n    pub key_positions: Vec<usize>,\n', KEYS),
    (CORE, ' reading_positions: vec![],', ' reading_positions: vec![], key_positions: vec![],', KEYS),
    (CORE, '\n        c.reading_positions = nodes.iter()', '\n        c.key_positions = nodes.iter().map(|&node| english::node_order(chunks, node).0).collect();\n        c.reading_positions = nodes.iter()', KEYS),
    (CORE, '\npub struct Engine<B> {\n', '\npub static FILTER: std::sync::OnceLock<fn(&str, &mut Vec<Edge>)> = std::sync::OnceLock::new();\n\npub struct Engine<B> {\n', HIDE),
    (CORE, '\n        let (reading, mut edges) = self.lexicon.lattice(&hira_to_kata(reading));\n', '\n        let (reading, mut edges) = self.lexicon.lattice(&hira_to_kata(reading));\n        if let Some(filter) = FILTER.get() { filter(&reading, &mut edges); }\n', HIDE),
    (CORE, '\n    history: History,\n', '\n    history: History,\n    pub learned: Option<Box<dyn Fn(&str, &[Edge], &mut [f32]) + Send>>,\n', LEARN),
    (CORE, ' history: History::new(),', ' history: History::new(), learned: None,', LEARN),
    (CORE, ' self.now(), &mut conversion.bonus);\n', ' self.now(), &mut conversion.bonus);\n        if let Some(add) = &self.learned { add(&reading, &edges, &mut conversion.bonus); }\n', LEARN),
    (BRACKETS, "            '」' => self.stack.last().and_then(|&open| open_to_close(open)),\n", "            '」' => None,\n", '閉じ括弧のキーは、開いている括弧の種類によらず「」」にする（Apple の日本語入力と同じ）'),
    (CORE, '\npub struct Engine<B> {\n', '\npub static SPELLING: std::sync::OnceLock<fn(&str) -> f32> = std::sync::OnceLock::new();\n\npub struct Engine<B> {\n', CASE),
    (CORE, '            c.bonus.push(edge.user.map_or(0.0, |i| ', '            c.bonus.push(edge.user.map_or_else(|| SPELLING.get().map_or(0.0, |f| f(&edge.surface)), |i| ', CASE),
    (CORE, ' => values[&edge.span] + rules::ENGLISH_CLEAN,', ' => values[&edge.span] + rules::ENGLISH_CLEAN + TYPED_LIKE.get().map_or(0.0, |f| f(english, &edge.surface)),', TYPING),
    (CORE, '\npub struct Engine<B> {\n', '\npub static TYPED_LIKE: std::sync::OnceLock<fn(&EnglishLexicon, &str) -> f32> = std::sync::OnceLock::new();\n\npub struct Engine<B> {\n', TYPING),
    # 余りの英字が無い入力（commitsuru → こっみつる）では、かなの境界で終わる単語しか候補にならない
    (ENGLISH, '            if !kana_at.contains_key(&b) {\n                continue;\n', '            let longer = |c: usize| (b..c).any(|k| leftover.contains(&k)) && english.words.get(&keys[a..c].iter().collect::<String>()).is_some_and(|w| w.count >= MIN_CLEAN_COUNT);\n            if !bridge_ok(b, &mut bridges) || (b + 1..=keys.len().min(a + max_len)).any(longer) {\n                continue;\n', 'かなの途中で終わる英単語（commit|suru）を、余りの英字が無くても候補にする'),
    (ENGLISH, 'let kana: String = reading[kana_at[&a]..kana_at[&b]].iter().collect();', 'let kana: String = kana_at.get(&b).map_or_else(|| reading_of(&table.compose(&keys[a..b])), |&end| reading[kana_at[&a]..end].iter().collect());', 'かなの途中で終わる英単語（commit|suru）を、余りの英字が無くても候補にする'),
    (ENGLISH, 'if japanese {', 'if japanese && crate::engine::TYPED_LIKE.get().is_none_or(|f| f(english, &key) <= 0.0) {', 'ローマ字で使わないつづり（co、la など）なら、日本語と同じ読みでも英単語を候補にする（code と「小出」）'),
    (ENGLISH, '            if count < min_count_by_len(b - a) {\n', '            if count < min_count_by_len(b - a) || a > 0 && leftover.contains(&(a - 1)) || kana_at.contains_key(&b) && leftover.contains(&b) && (b..keys.len()).any(|k| !leftover.contains(&k)) {\n', '余りの英字に接する単語は、英字が必ず残るため候補から除く（slackde の sla）'),
    (ENGLISH, 'let run = run_of[&first];', 'let run = first;', '英単語が続く場合（githubnourlwoslack）も漏れないよう、余りの英字ごとに候補を残す'),
    (ENGLISH, 'let run_of: ', 'let _run_of: ', '未使用の変数の警告を消す'),
    (CORE, 'let mut extra_protected: Vec<u32> = Vec::new();', 'let words: Vec<usize> = (0..clean.len()).filter(|&e| clean[e]).collect();\n        let mut extra_protected: Vec<u32> = best_through_in(&pass, &lattice, &c.surfaces, &span, &words, rules::THROUGH, rules::PER_SPAN).into_iter().flat_map(|(_, path)| path).collect();', '余りの英字が無い英単語（commit|suru）も、言語モデルで比較するまで残す'),
    (CMAKE, 'set(GGML_NATIVE ON CACHE BOOL "" FORCE)\n', 'set(GGML_NATIVE OFF CACHE BOOL "" FORCE)\n', 'M1 でも動く命令だけでビルドする'),
    (CMAKE, '\nadd_subdirectory("${MITSUME_ENGINE_ROOT}/third_party/ggml"', '\nadd_compile_options("-ffile-prefix-map=${MITSUME_ENGINE_ROOT}=mitsume" "-ffile-prefix-map=${CMAKE_BINARY_DIR}=build")\nadd_subdirectory("${MITSUME_ENGINE_ROOT}/third_party/ggml"', 'ビルドした Mac のパス（ユーザー名を含む）を成果物に残さない'),
    # 長い読みの後に短い読みを変換すると、キャッシュの再利用の判定が外れて異常終了することがある
    # 失敗を返せば、engine/src/lib.rs の converted が最初から計算し直す
    (LM, '    if (!lm || dag_len == 0) return -1;\n', '''    if (!lm || dag_len == 0) return -1;
    {
        const auto & kept = lm->direct_sme2 ? lm->direct_sme2->cached_prefix_ids : lm->cached_prefix_ids;
        const size_t left = lm->direct_sme2 ? lm->direct_sme2->cached_dag_len : lm->cached_dag_len, R = reuse_tokens, M = dag_len;
        const bool same = std::equal(kept.begin(), kept.end(), prefix_ids, prefix_ids + prefix_len);
        if (mask_rows != (!same ? prefix_len + M : R == M && left == M ? 0 : R >= 2 && R < M && left >= R ? M - R : M)) return -1;
    }
''', 'キャッシュと一致しない要求を失敗にする'),
]
# medium を CPU で動かすときだけ効く
# スピンで待つと、高負荷時に遅れたスレッドが CPU を得られず秒単位で止まるため、途中からスリープする
WAIT = [
    (CPU, '#include "ggml-cpu-impl.h"\n', '#include "ggml-cpu-impl.h"\n#include <pthread.h>\n#include <pthread/qos.h>\n#include <os/os_sync_wait_on_address.h>\n', SLEEP),
    (CPU, '        atomic_fetch_add_explicit(&tp->n_barrier_passed, 1, memory_order_seq_cst);\n', '        atomic_fetch_add_explicit(&tp->n_barrier_passed, 1, memory_order_seq_cst);\n        os_sync_wake_by_address_all((void *) &tp->n_barrier_passed, sizeof(int), OS_SYNC_WAKE_BY_ADDRESS_NONE);\n', SLEEP),
    (CPU, '    while (atomic_load_explicit(&tp->n_barrier_passed, memory_order_relaxed) == n_passed) {\n        ggml_thread_cpu_relax();\n',
     '    for (int spins = 0; atomic_load_explicit(&tp->n_barrier_passed, memory_order_relaxed) == n_passed;) {\n        ggml_thread_cpu_relax();\n        if (++spins > 4000) os_sync_wait_on_address((void *) &tp->n_barrier_passed, (uint64_t) (uint32_t) n_passed, sizeof(int), OS_SYNC_WAIT_ON_ADDRESS_NONE);\n', SLEEP),
    (CPU, 'static thread_ret_t ggml_graph_compute_secondary_thread(void* data) {\n', 'static thread_ret_t ggml_graph_compute_secondary_thread(void* data) {\n    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);\n', '優先度を上げる'),
]

root, text, failed = sys.argv[1], {}, False
for edits, needed in (EDITS, True), (WAIT, False):
    for file in {e[0] for e in edits} - text.keys(): text[file] = open(p, encoding='utf-8').read() if os.path.exists(p := os.path.join(root, file)) else ''
    missing = [(file, n, old, why) for file, old, new, why in edits if (n := text[file].count(old)) != 1]
    for file, n, old, why in missing: print(f'置き換えできません: {file} に {n}か所（{why}）\n    {old.strip()}')
    # 待つ側だけ書き換わるとデッドロックするため、全部そろった場合だけ適用する
    if missing: failed |= needed; print('' if needed else 'medium を CPU で動かす場合だけの変更のため、省略して続行します'); continue
    for file, old, new, why in edits: text[file] = text[file].replace(old, new)
if failed: sys.exit('mitsume-engine を書き換えられませんでした')
for file, s in text.items():
    if s: open(os.path.join(root, file), 'w', encoding='utf-8').write(s)
