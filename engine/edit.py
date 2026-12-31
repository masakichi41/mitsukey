"""mitsume-engine のソースを書き換える

使い方: edit.py <mitsume-engine のフォルダ>           書き換える
        edit.py --check <mitsume-engine のフォルダ>   書き換えられるかだけを調べる（Mitsume を更新する前の確認用）

前後の行が変わっただけで適用できなくなる patch は使わず、1か所ずつ置き換える
元の文字列がちょうど1か所に無ければ、書き換えずに失敗で終わる
"""
import os
import sys
from typing import NamedTuple

CORE = 'crates/mitsume-core/src/engine.rs'
ENGLISH = 'crates/mitsume-core/src/english.rs'
BRACKETS = 'crates/mitsume-core/src/brackets.rs'
GGML = 'crates/mitsume-ggml/src/lib.rs'
LM = 'crates/mitsume-ggml/cpp/ggml_charlm.cpp'
CMAKE = 'crates/mitsume-ggml/cpp/CMakeLists.txt'
CPU = 'third_party/ggml/src/ggml-cpu/ggml-cpu.c'

# 複数の置き換えに共通する理由
DIRECT = '言語モデルを engine/src/lm.rs から直接使う'
KEYS = 'ローマ字のままの変換で、各語に対応するキー入力の範囲を取得する'
HIDE = '辞書の一部の語を候補から除く'
LEARN = '学習した表記に加点する（engine/src/learned.rs）'
CASE = '英単語の大文字と小文字を選ぶ（engine/src/spelling.rs）'
TYPING = 'つづりが英語らしい単語に加点する（engine/src/spelling.rs）'
MIDWAY = 'かなの途中で終わる英単語（commit|suru）を、余りの英字が無くても候補にする'
SLEEP = '待機中のスレッドをスリープさせる'


class Edit(NamedTuple):
    file: str
    why: str
    old: str
    new: str


# 上から順に適用する（Engine の定義の前に static を足す置き換えのように、前の結果に重ねるものがある）
EDITS = [
    Edit(GGML, DIRECT, old='\nenum LmHolder {', new='\npub enum LmHolder {'),
    Edit(GGML, DIRECT, old='\n    lm: LmHolder,\n', new='\n    pub lm: LmHolder,\n'),
    Edit(GGML, DIRECT, old='\n    lm_cache: ForwardDagCache,\n', new='\n    pub lm_cache: ForwardDagCache,\n'),
    Edit(
        CORE, KEYS,
        old='\n    reading_positions: Vec<(usize, usize)>,\n',
        new='\n    reading_positions: Vec<(usize, usize)>,\n'
            '    pub key_positions: Vec<usize>,\n',
    ),
    Edit(
        CORE, KEYS,
        old=' reading_positions: vec![],',
        new=' reading_positions: vec![], key_positions: vec![],',
    ),
    Edit(
        CORE, KEYS,
        old='\n        c.reading_positions = nodes.iter()',
        new='\n        c.key_positions = nodes.iter().map(|&node| english::node_order(chunks, node).0).collect();'
            '\n        c.reading_positions = nodes.iter()',
    ),
    Edit(
        CORE, HIDE,
        old='\npub struct Engine<B> {\n',
        new='\npub static FILTER: std::sync::OnceLock<fn(&str, &mut Vec<Edge>)> = std::sync::OnceLock::new();\n'
            '\npub struct Engine<B> {\n',
    ),
    Edit(
        CORE, HIDE,
        old='\n        let (reading, mut edges) = self.lexicon.lattice(&hira_to_kata(reading));\n',
        new='\n        let (reading, mut edges) = self.lexicon.lattice(&hira_to_kata(reading));\n'
            '        if let Some(filter) = FILTER.get() { filter(&reading, &mut edges); }\n',
    ),
    Edit(
        CORE, LEARN,
        old='\n    history: History,\n',
        new='\n    history: History,\n'
            '    pub learned: Option<Box<dyn Fn(&str, &[Edge], &mut [f32]) + Send>>,\n',
    ),
    Edit(
        CORE, LEARN,
        old=' history: History::new(),',
        new=' history: History::new(), learned: None,',
    ),
    Edit(
        CORE, LEARN,
        old=' self.now(), &mut conversion.bonus);\n',
        new=' self.now(), &mut conversion.bonus);\n'
            '        if let Some(add) = &self.learned { add(&reading, &edges, &mut conversion.bonus); }\n',
    ),
    Edit(
        BRACKETS, '閉じ括弧のキーは、開いている括弧の種類によらず「」」にする（Apple の日本語入力と同じ）',
        old="            '」' => self.stack.last().and_then(|&open| open_to_close(open)),\n",
        new="            '」' => None,\n",
    ),
    Edit(
        CORE, CASE,
        old='\npub struct Engine<B> {\n',
        new='\npub static SPELLING: std::sync::OnceLock<fn(&str) -> f32> = std::sync::OnceLock::new();\n'
            '\npub struct Engine<B> {\n',
    ),
    Edit(
        CORE, CASE,
        old='            c.bonus.push(edge.user.map_or(0.0, |i| ',
        new='            c.bonus.push(edge.user.map_or_else('
            '|| SPELLING.get().map_or(0.0, |f| f(&edge.surface)), |i| ',
    ),
    Edit(
        CORE, TYPING,
        old=' => values[&edge.span] + rules::ENGLISH_CLEAN,',
        new=' => values[&edge.span] + rules::ENGLISH_CLEAN'
            ' + TYPED_LIKE.get().map_or(0.0, |f| f(english, &edge.surface)),',
    ),
    Edit(
        CORE, TYPING,
        old='\npub struct Engine<B> {\n',
        new='\npub static TYPED_LIKE: std::sync::OnceLock<fn(&EnglishLexicon, &str) -> f32>'
            ' = std::sync::OnceLock::new();\n'
            '\npub struct Engine<B> {\n',
    ),
    # 余りの英字が無い入力（commitsuru → こっみつる）では、かなの境界で終わる単語しか候補にならない
    Edit(
        ENGLISH, MIDWAY,
        old='            if !kana_at.contains_key(&b) {\n'
            '                continue;\n',
        new='            let longer = |c: usize| (b..c).any(|k| leftover.contains(&k))'
            ' && english.words.get(&keys[a..c].iter().collect::<String>())'
            '.is_some_and(|w| w.count >= MIN_CLEAN_COUNT);\n'
            '            if !bridge_ok(b, &mut bridges) || (b + 1..=keys.len().min(a + max_len)).any(longer) {\n'
            '                continue;\n',
    ),
    Edit(
        ENGLISH, MIDWAY,
        old='let kana: String = reading[kana_at[&a]..kana_at[&b]].iter().collect();',
        new='let kana: String = kana_at.get(&b).map_or_else('
            '|| reading_of(&table.compose(&keys[a..b])), |&end| reading[kana_at[&a]..end].iter().collect());',
    ),
    Edit(
        ENGLISH, 'ローマ字で使わないつづり（co、la など）なら、日本語と同じ読みでも英単語を候補にする（code と「小出」）',
        old='if japanese {',
        new='if japanese && crate::engine::TYPED_LIKE.get().is_none_or(|f| f(english, &key) <= 0.0) {',
    ),
    Edit(
        ENGLISH, '余りの英字に接する単語は、英字が必ず残るため候補から除く（slackde の sla）',
        old='            if count < min_count_by_len(b - a) {\n',
        new='            if count < min_count_by_len(b - a)'
            ' || a > 0 && leftover.contains(&(a - 1))'
            ' || kana_at.contains_key(&b) && leftover.contains(&b) && (b..keys.len()).any(|k| !leftover.contains(&k))'
            ' {\n',
    ),
    Edit(
        ENGLISH, '英単語が続く場合（githubnourlwoslack）も漏れないよう、余りの英字ごとに候補を残す',
        old='let run = run_of[&first];',
        new='let run = first;',
    ),
    Edit(ENGLISH, '未使用の変数の警告を消す', old='let run_of: ', new='let _run_of: '),
    Edit(
        CORE, '余りの英字が無い英単語（commit|suru）も、言語モデルで比較するまで残す',
        old='let mut extra_protected: Vec<u32> = Vec::new();',
        new='let words: Vec<usize> = (0..clean.len()).filter(|&e| clean[e]).collect();\n'
            '        let mut extra_protected: Vec<u32> = best_through_in('
            '&pass, &lattice, &c.surfaces, &span, &words, rules::THROUGH, rules::PER_SPAN)'
            '.into_iter().flat_map(|(_, path)| path).collect();',
    ),
    Edit(
        CMAKE, 'M1 でも動く命令だけでビルドする',
        old='set(GGML_NATIVE ON CACHE BOOL "" FORCE)\n',
        new='set(GGML_NATIVE OFF CACHE BOOL "" FORCE)\n',
    ),
    Edit(
        CMAKE, 'ビルドした Mac のパス（ユーザー名を含む）を成果物に残さない',
        old='\nadd_subdirectory("${MITSUME_ENGINE_ROOT}/third_party/ggml"',
        new='\nadd_compile_options('
            '"-ffile-prefix-map=${MITSUME_ENGINE_ROOT}=mitsume" "-ffile-prefix-map=${CMAKE_BINARY_DIR}=build")'
            '\nadd_subdirectory("${MITSUME_ENGINE_ROOT}/third_party/ggml"',
    ),
    # 長い読みの後に短い読みを変換すると、キャッシュの再利用の判定が外れて異常終了することがある
    # 失敗を返せば、engine/src/lib.rs の converted が最初から計算し直す
    Edit(
        LM, 'キャッシュと一致しない要求を失敗にする',
        old='    if (!lm || dag_len == 0) return -1;\n',
        new='''    if (!lm || dag_len == 0) return -1;
    {
        const auto & kept = lm->direct_sme2 ? lm->direct_sme2->cached_prefix_ids : lm->cached_prefix_ids;
        const size_t left = lm->direct_sme2 ? lm->direct_sme2->cached_dag_len : lm->cached_dag_len, R = reuse_tokens, M = dag_len;
        const bool same = std::equal(kept.begin(), kept.end(), prefix_ids, prefix_ids + prefix_len);
        if (mask_rows != (!same ? prefix_len + M : R == M && left == M ? 0 : R >= 2 && R < M && left >= R ? M - R : M)) return -1;
    }
''',
    ),
]

# medium を CPU で動かすときだけ効く
# スピンで待つと、高負荷時に遅れたスレッドが CPU を得られず秒単位で止まるため、途中からスリープする
# 待つ側だけ書き換わるとデッドロックするため、全部そろった場合だけ適用する
WAIT = [
    Edit(
        CPU, SLEEP,
        old='#include "ggml-cpu-impl.h"\n',
        new='#include "ggml-cpu-impl.h"\n'
            '#include <pthread.h>\n'
            '#include <pthread/qos.h>\n'
            '#include <os/os_sync_wait_on_address.h>\n',
    ),
    Edit(
        CPU, SLEEP,
        old='        atomic_fetch_add_explicit(&tp->n_barrier_passed, 1, memory_order_seq_cst);\n',
        new='        atomic_fetch_add_explicit(&tp->n_barrier_passed, 1, memory_order_seq_cst);\n'
            '        os_sync_wake_by_address_all('
            '(void *) &tp->n_barrier_passed, sizeof(int), OS_SYNC_WAKE_BY_ADDRESS_NONE);\n',
    ),
    Edit(
        CPU, SLEEP,
        old='    while (atomic_load_explicit(&tp->n_barrier_passed, memory_order_relaxed) == n_passed) {\n'
            '        ggml_thread_cpu_relax();\n',
        new='    for (int spins = 0;'
            ' atomic_load_explicit(&tp->n_barrier_passed, memory_order_relaxed) == n_passed;) {\n'
            '        ggml_thread_cpu_relax();\n'
            '        if (++spins > 4000) os_sync_wait_on_address('
            '(void *) &tp->n_barrier_passed, (uint64_t) (uint32_t) n_passed, sizeof(int),'
            ' OS_SYNC_WAIT_ON_ADDRESS_NONE);\n',
    ),
    Edit(
        CPU, '優先度を上げる',
        old='static thread_ret_t ggml_graph_compute_secondary_thread(void* data) {\n',
        new='static thread_ret_t ggml_graph_compute_secondary_thread(void* data) {\n'
            '    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);\n',
    ),
]


def apply(edits, text):
    """edits を順に text（ファイル → 内容）へ適用し、置き換えられなかったものを件数とともに返す"""
    failed = []
    for edit in edits:
        # 前の置き換えの結果に対して数えるため、置き換えどうしが干渉した場合もここで分かる
        count = text[edit.file].count(edit.old)
        if count == 1:
            text[edit.file] = text[edit.file].replace(edit.old, edit.new)
        else:
            failed.append((edit, count))
    return failed


def main(args):
    check = args[:1] == ['--check']
    if len(args) != 1 + check:
        sys.exit(__doc__)
    root = args[-1]
    before = {}
    for file in {edit.file for edit in EDITS + WAIT}:
        path = os.path.join(root, file)
        before[file] = open(path, encoding='utf-8').read() if os.path.exists(path) else ''
    text, ok = dict(before), True
    for edits, needed in (EDITS, True), (WAIT, False):
        trial = dict(text)
        failed = apply(edits, trial)
        for edit, count in failed:
            print(f'置き換えできません: {edit.file} に {count}か所（{edit.why}）\n    {edit.old.strip()}')
        if not failed:
            text = trial
        elif needed:
            ok = False
        else:
            print('medium を CPU で動かす場合だけの変更のため、省略して続行します')
    if not ok:
        sys.exit('mitsume-engine を書き換えられませんでした')
    if check:
        print('mitsume-engine を書き換えられます')
        return
    for file, new in text.items():
        if new != before[file]:
            open(os.path.join(root, file), 'w', encoding='utf-8').write(new)


if __name__ == '__main__':
    main(sys.argv[1:])
