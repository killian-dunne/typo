#pragma once
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

struct TypoModel;

// One replacement. Offsets are UTF-8 bytes in the original text.
// `gain` says how strongly the model preferred the new spelling (log odds).
typedef struct {
    int32_t start;
    int32_t end;
    int32_t from; // UTF-8 byte range in the corrected text
    int32_t to;
    float gain;
} TypoEdit;

// Decides whether a replacement is a believable slip of the fingers. A null
// `replacement` asks whether the typed word may change at all. `whole` is set
// when the word is one part of a longer run without spaces, such as "him/her"
// or "(maybe", and holds that run.
typedef bool (*TypoAccept)(void *context, const char *typed, const char *replacement, const char *whole, float gain);

// Each language (0 English, 1 Spanish) has a fixed set of instructions and
// examples. The model reads both once at launch and reuses the result for
// every check. `openings` holds a harmless first sentence for each language.
struct TypoModel *typo_model_open(const char *path, const char *const *prompts, const char *const *openings);

// Any other language uses the third place (2), one language at a time. Puts
// the instructions of a language there. Returns 0 or an error.
int32_t typo_model_teach(struct TypoModel *model, const char *prompt, const char *opening);

// Returns the number of edits, or a negative error. `output` receives the
// corrected text, null terminated. `before` is the rest of the paragraph. The
// model reads `before` for its meaning and never changes it.
int32_t typo_model_correct(struct TypoModel *model, int32_t language, const char *before, const char *text, const char *suffix, float bias,
                           TypoAccept accept, void *context, char *output, int32_t capacity, TypoEdit *edits, int32_t maxEdits);

typedef void (*TypoOdd)(void *context, int32_t place, const char *word, float chance);
// Scores each word of the text and calls `found` for every likelier word that
// is one slip away. A score of 1 means that the word has no place of its own.
int32_t typo_model_odd(struct TypoModel *model, int32_t language, const char *before, const char *text, const int32_t *starts, const int32_t *ends,
                       int32_t count, float margin, float floor, TypoOdd found, void *context, float *scores);

// Compares whole phrases. Each option continues the corrected text `start`.
// `scores` receives how likely the model finds each option (log probability).
// `ends` marks options that finish the sentence. Without a `suffix`, the model
// never sees `text` and only judges how natural each option reads. Returns 0
// or an error.
int32_t typo_model_compare(struct TypoModel *model, int32_t language, const char *before, const char *text, const char *suffix,
                           const char *start, const char *const *options, int32_t count, bool ends, float *scores);

#ifdef __cplusplus
}
#endif
