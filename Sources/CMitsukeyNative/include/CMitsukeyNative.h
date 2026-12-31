#ifndef CMITSUKEYNATIVE_H
#define CMITSUKEYNATIVE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// 変換エンジン（engine/src/lib.rs）の C API
//
// 呼び出しの決まり
// - スレッドセーフではない。同じエンジンへの呼び出しは、同時に行わない（Swift 側は1つのキューから呼ぶ）
// - 引数の文字列は NUL で終わる UTF-8。NULL と UTF-8 でない文字列は、空文字列として扱う
// - 戻り値の char * は呼び出し側が所有し、mitsukey_engine_free_string で解放する（free は使わない）
// - 失敗したときは NULL か false を返す。Rust 側の panic も、失敗として同じ値を返す
// - エンジンが NULL なら何もせず、失敗の値を返す
// - 語の開始と終了は、読み（keys が true ならキー入力）の先頭から数えた文字数
typedef struct MitsukeyMitsume MitsukeyMitsume;

// model_dir のモデルを読み込む。threads は 0 なら自動。開けなければ NULL
// 戻り値は mitsukey_engine_close で閉じる
MitsukeyMitsume *mitsukey_engine_open(const char *model_dir, bool gpu, int32_t threads);
// NULL を渡してもよい
void mitsukey_engine_close(MitsukeyMitsume *);
// このライブラリが返した文字列を解放する。NULL を渡してもよい
void mitsukey_engine_free_string(char *);

// 文全体を変換する。context は入力位置の左にある文、keys が true なら input はローマ字のキー入力
// 戻り値は JSON: [{"score", "words": [[表記, 開始, 終了]...]}...]
// keys が false なら、末尾に点数に関係なく勧める候補 [{"kind", "words"}...] が続く
char *mitsukey_engine_convert(MitsukeyMitsume *, const char *context, const char *input, bool keys, uint32_t limit);
// 読みの候補の一覧。戻り値は JSON: [{"words": [[表記, 開始, 終了]...], "likely"}...]
char *mitsukey_engine_candidates(MitsukeyMitsume *, const char *context, const char *reading, uint32_t limit);

// 確定した語を学習する。words は JSON: [[表記, 開始, 終了, 選び直したか]...]
bool mitsukey_engine_learn(MitsukeyMitsume *, const char *reading, const char *words);
// dir/history.tsv を読む。読めないファイルは history.broken に改名し、学習なしで続ける
void mitsukey_engine_load_learning(MitsukeyMitsume *, const char *dir);
// dir/history.tsv に保存する
bool mitsukey_engine_save_learning(MitsukeyMitsume *, const char *dir);
void mitsukey_engine_clear_learning(MitsukeyMitsume *);
// 1語の学習を消す。戻り値は mitsukey_engine_restore で元に戻せる行（学習していなければ空文字列）
char *mitsukey_engine_forget(MitsukeyMitsume *, const char *reading, const char *surface);
// mitsukey_engine_forget が返した行を元に戻す。行を読めなければ false
bool mitsukey_engine_restore(MitsukeyMitsume *, const char *rows);

void mitsukey_engine_show_emoji(MitsukeyMitsume *, bool on);
// 登録語を置き換える。words は JSON: [[読み, 表記, 入力途中の変換にも出すか]...]
// uses が false の間は、登録語とその学習を使わない。戻り値は、学習を変更したため保存が必要か
bool mitsukey_engine_set_words(MitsukeyMitsume *, const char *words, bool uses);

#ifdef __cplusplus
}
#endif
#endif
