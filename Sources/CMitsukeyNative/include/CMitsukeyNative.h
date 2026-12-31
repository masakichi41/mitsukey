#ifndef CMITSUKEYNATIVE_H
#define CMITSUKEYNATIVE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// engine/src/lib.rs
typedef struct MitsukeyMitsume MitsukeyMitsume;
MitsukeyMitsume *mitsukey_engine_open(const char *model_dir, bool gpu, int32_t threads);
void mitsukey_engine_close(MitsukeyMitsume *);
void mitsukey_engine_free_string(char *);
char *mitsukey_engine_convert(MitsukeyMitsume *, const char *context, const char *input, bool keys, uint32_t limit);
char *mitsukey_engine_candidates(MitsukeyMitsume *, const char *context, const char *reading, uint32_t limit);
bool mitsukey_engine_learn(MitsukeyMitsume *, const char *reading, const char *words);
void mitsukey_engine_load_learning(MitsukeyMitsume *, const char *dir);
bool mitsukey_engine_save_learning(MitsukeyMitsume *, const char *dir);
void mitsukey_engine_clear_learning(MitsukeyMitsume *);
char *mitsukey_engine_forget(MitsukeyMitsume *, const char *reading, const char *surface);
bool mitsukey_engine_restore(MitsukeyMitsume *, const char *rows);
void mitsukey_engine_show_emoji(MitsukeyMitsume *, bool on);
bool mitsukey_engine_set_words(MitsukeyMitsume *, const char *words, bool uses);

#ifdef __cplusplus
}
#endif
#endif
