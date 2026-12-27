#include "GemmaBridge.h"
#include "llama.h"
#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstring>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

// The corrected sentence is nearly the same as the typed sentence. Hand the
// typed words to the model as a draft and read the model's own preference at
// every position from a single pass. Extra passes happen only at a typo, so
// the cost follows the number of typos, never the length of the sentence.

namespace {
using Tokens = std::vector<llama_token>;
constexpr int width = 17; // the text itself and up to 16 options at once
constexpr int reading = width; // plain text, without instructions
// Gemma looks back 512 tokens in most layers, and llama.cpp gives older cells
// away once a longer text has moved past them. The next, shorter text would
// miss its instructions. Extra sequences hold the cells in short blocks, so
// no cell ever counts as out of reach.
constexpr int block = 500, blocks = 8, holding = reading + 1;
// Each language keeps its own instructions in the cache, so English answers
// never depend on the Spanish examples.
constexpr int languages = 3, texts = languages + 1, second = holding + texts * blocks, third = second + 1;
constexpr int sequences = third + 1;
std::mutex accessLock;
bool blank(char c) { return c == ' ' || c == '\t' || c == '\n' || c == '\r'; }
// Apostrophes and accented letters belong to a word. Other punctuation ends it.
bool lettered(char c) { return std::isalnum((unsigned char)c) || c == '\'' || (c & 0x80); }
// Except for the Spanish opening marks and angle quotes, two bytes each: ¿ ¡ « ».
bool opener(const std::string &s, size_t i) {
    auto at = [&](size_t k) { return k < s.size() ? (unsigned char)s[k] : 0; };
    auto mark = [](int c) { return c == 0xBF || c == 0xA1 || c == 0xAB || c == 0xBB; };
    return (at(i) == 0xC2 && mark(at(i + 1))) || (i > 0 && at(i - 1) == 0xC2 && mark(at(i)));
}
bool lettered(const std::string &s, size_t i) { return lettered(s[i]) && !opener(s, i); }
}

struct TypoModel {
    llama_model *weights = nullptr;
    llama_context *context = nullptr;
    llama_batch_ext *batch = nullptr;
    const llama_vocab *vocab = nullptr;
    int vocabulary = 0;
    int limit = 0;
    int prefix = 0; // tokens of the fixed prompt that stay in the cache
    int past = 0;   // accepted tokens
    Tokens cells;   // tokens after the fixed prompt that the cache holds now
    Tokens plain;   // the same for the plain text
    int language = 0;
    int prefixes[languages] = {};
    std::string openings[languages]; // a harmless first sentence

    ~TypoModel() {
        if (batch) llama_batch_ext_free(batch);
        if (context) llama_free(context);
        if (weights) llama_model_free(weights);
    }

    Tokens tokenize(const std::string &text, bool first, bool special) const {
        Tokens row(text.size() + 8);
        int n = llama_tokenize(vocab, text.data(), int(text.size()), row.data(), int(row.size()), first, special);
        row.resize(std::max(0, n));
        return row;
    }

    std::string piece(llama_token token) const {
        char buffer[256];
        int n = llama_token_to_piece(vocab, token, buffer, sizeof buffer, 0, false);
        return std::string(buffer, std::max(0, n));
    }

    int home() const { return language == 0 ? 0 : language == 1 ? second : third; }
    static int held(int sequence) { return holding + (sequence == reading ? 1 : sequence == second ? 2 : sequence == third ? 3 : 0) * blocks; }

    // Drop everything from `from` on.
    bool cut(int sequence, int from) {
        auto *memory = llama_get_memory(context);
        if (!llama_memory_seq_rm(memory, sequence, from, -1)) return false;
        for (int b = from / block; b < blocks; ++b) llama_memory_seq_rm(memory, held(sequence) + b, from, -1);
        return true;
    }

    // Switch languages. Only the instructions of the other language stay.
    bool speak(int next) {
        if (next < 0 || next >= languages || !prefixes[next]) return false;
        if (next == language) return true;
        if (!cut(home(), prefix)) return false;
        cells.clear();
        language = next;
        prefix = past = prefixes[next];
        return true;
    }

    // Replace everything from `from` on with `row`.
    bool write(int sequence, int from, const Tokens &row, bool all, bool last) {
        if (row.empty() || from + int(row.size()) > limit) return false;
        auto *memory = llama_get_memory(context);
        const int first = held(sequence);
        if (!cut(sequence, from)) return false;
        llama_batch_ext_clear(batch);
        for (size_t i = 0; i < row.size(); ++i) {
            llama_pos position = from + int(i);
            int index = llama_batch_ext_add_token(batch, sequence, row[i]);
            if (index < 0 || !llama_batch_ext_set_pos(batch, index, &position) ||
                !llama_batch_ext_set_output_logits(batch, index, all || (last && i + 1 == row.size()))) return false;
        }
        if (llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) return false;
        const int end = from + int(row.size());
        for (int b = from / block; b * block < end; ++b)
            llama_memory_seq_cp(memory, sequence, first + b, std::max(from, b * block), std::min(end, (b + 1) * block));
        return true;
    }

    // Decode after the accepted text. Rejected drafts are dropped first.
    bool decode(const Tokens &row, bool outputs) {
        if (prefix) cells.resize(std::min<size_t>(cells.size(), past - prefix));
        if (!write(home(), past, row, outputs, outputs)) { cells.clear(); return false; }
        if (prefix) cells.insert(cells.end(), row.begin(), row.end());
        return true;
    }

    // Everything the model reads before it writes: the paragraph as an earlier
    // message that was already copied, then the text to check.
    Tokens question(const std::string &before, const std::string &text, const std::string &suffix) const {
        Tokens row;
        const Tokens turn = tokenize(suffix, false, true);
        auto add = [&](const Tokens &more) { row.insert(row.end(), more.begin(), more.end()); };
        if (!before.empty()) {
            const Tokens paragraph = tokenize(before, false, false);
            add(paragraph); add(turn); add(paragraph);
            add(tokenize("<turn|>\n<|turn>user\n", false, true));
        }
        add(tokenize(text, false, false));
        add(turn);
        return row;
    }

    // Keep what the cache already holds. The next decode adds the rest of
    // `row`, always including its last token.
    int reuse(const Tokens &row) {
        size_t same = 0;
        while (same < cells.size() && same + 1 < row.size() && cells[same] == row[same]) ++same;
        past = prefix + int(same);
        return int(same);
    }

    // Log probability of one token.
    float chance(const float *logits, llama_token token) {
        float peak = 0, sum = 0;
        vDSP_maxv(logits, 1, &peak, vocabulary);
        const float down = -peak;
        scratch.resize(vocabulary);
        vDSP_vsadd(logits, 1, &down, scratch.data(), 1, vocabulary);
        vvexpf(scratch.data(), scratch.data(), &vocabulary);
        vDSP_sve(scratch.data(), 1, &sum, vocabulary);
        return logits[token] - peak - std::log(sum);
    }
    std::vector<float> scratch;

    llama_token best(const float *logits) const {
        float peak;
        vDSP_Length index;
        vDSP_maxvi(logits, 1, &peak, &index, vocabulary);
        return llama_token(index);
    }
};

TypoModel *typo_model_open(const char *path, const char *const *prompts, const char *const *openings) {
    std::lock_guard<std::mutex> guard(accessLock);
    // Do not write model inputs, token IDs or library diagnostics to disk.
    llama_log_set([](ggml_log_level, const char *, void *) {}, nullptr);
    llama_backend_init();
    auto model = std::make_unique<TypoModel>();
    auto mp = llama_model_default_params();
    mp.n_gpu_layers = 99;
    model->weights = llama_model_load_from_file(path, mp);
    if (!model->weights) return nullptr;
    model->vocab = llama_model_get_vocab(model->weights);
    model->vocabulary = llama_vocab_n_tokens(model->vocab);
    auto cp = llama_context_default_params();
    model->limit = block * blocks;
    cp.n_ctx = 6144;
    cp.n_batch = cp.n_ubatch = 1024;
    cp.n_seq_max = sequences;
    cp.kv_unified = true;
    cp.swa_full = true; // rejected drafts must be removable at any position
    cp.n_threads = cp.n_threads_batch = 4;
    model->context = llama_init_from_model(model->weights, cp);
    if (!model->context) return nullptr;
    model->batch = llama_batch_ext_init(model->context);
    if (!model->batch) return nullptr;
    for (int i = 1; i >= 0; --i) {
        const Tokens fixed = model->tokenize(prompts[i], true, true);
        if (fixed.empty() || fixed.size() > 1024) return nullptr;
        model->language = i;
        model->prefix = model->past = 0;
        if (!model->decode(fixed, false)) return nullptr;
        llama_synchronize(model->context);
        model->prefix = model->past = model->prefixes[i] = int(fixed.size());
        model->openings[i] = openings[i];
    }
    // Construct the owner after Metal initializes. Its destructor must run
    // before llama.cpp releases the system devices, including on app quit.
    struct Owner {
        std::unique_ptr<TypoModel> value;
        ~Owner() {
            std::lock_guard<std::mutex> guard(accessLock);
            value.reset();
        }
    };
    static Owner owner;
    owner.value = std::move(model);
    return owner.value.get();
}

int32_t typo_model_teach(TypoModel *model, const char *prompt, const char *opening) {
    std::lock_guard<std::mutex> guard(accessLock);
    if (!model || !prompt || !opening) return -1;
    TypoModel &m = *model;
    if (m.language != 2 && !m.cut(m.home(), m.prefix)) return -2;
    m.cells.clear();
    m.language = 2;
    m.prefixes[2] = m.prefix = m.past = 0;
    const Tokens fixed = m.tokenize(prompt, true, true);
    if (fixed.empty() || fixed.size() > 1024 || !m.cut(third, 0) || !m.decode(fixed, false)) return -3;
    m.prefix = m.past = m.prefixes[2] = int(fixed.size());
    m.openings[2] = opening;
    return 0;
}

int32_t typo_model_correct(TypoModel *model, int32_t language, const char *before, const char *text, const char *suffix, float bias,
                           TypoAccept accept, void *context, char *output, int32_t capacity,
                           TypoEdit *edits, int32_t maxEdits) {
    std::lock_guard<std::mutex> guard(accessLock);
    if (!model || !text || !*text || !accept) return -1;
    TypoModel &m = *model;
    if (!m.speak(language)) return -2;
    const std::string source(text);
    Tokens lead = m.question(before ? before : "", source, suffix);
    lead.erase(lead.begin(), lead.begin() + m.reuse(lead));

    std::string result;
    std::vector<TypoEdit> found;
    size_t at = 0;     // bytes of the source already copied or replaced
    size_t locked = 0; // copy the source up to here without asking the model

    auto wordEnd = [&](size_t i) {
        while (i < source.size() && blank(source[i])) ++i;
        while (i < source.size() && !blank(source[i])) ++i;
        return i;
    };
    auto rest = [&](size_t i) {
        return i < source.size() ? m.tokenize(source.substr(i), false, false) : Tokens();
    };
    auto trimmed = [](const std::string &word) {
        size_t i = 0;
        while (i < word.size() && blank(word[i])) ++i;
        return word.substr(i);
    };
    // Decode certain tokens and check a draft of what follows in one pass.
    auto submit = [&](Tokens certain, const Tokens &draft) {
        const int count = int(certain.size());
        certain.insert(certain.end(), draft.begin(), draft.end());
        if (!m.decode(certain, true)) return false;
        m.past += count;
        return true;
    };

    Tokens draft = rest(0);
    int base = int(lead.size()) - 1; // batch row that predicts the next token
    size_t next = 0;                 // next draft token
    if (!submit(lead, draft)) return -3;

    // Continue from `at` when the first token is already known.
    auto resumeAt = [&](size_t position) {
        at = position;
        draft = rest(at);
        next = 0;
        if (draft.empty()) return true;
        if (!submit({draft[0]}, Tokens(draft.begin() + 1, draft.end()))) return false;
        const std::string p = m.piece(draft[0]);
        result += p;
        at += p.size();
        next = 1;
        base = 0;
        return true;
    };

    const Tokens mark = m.tokenize("?", false, false);
    const llama_token question = mark.size() == 1 ? mark[0] : -1;
    int spent = 0;
    while (next < draft.size()) {
        const float *logits = llama_get_logits_ith(m.context, base);
        if (!logits) return -4;
        const llama_token typed = draft[next];
        llama_token choice = at < locked ? typed : m.best(logits);
        auto copy = [&] {
            const std::string p = m.piece(typed);
            result += p;
            at += p.size();
            ++next; ++base; ++m.past;
        };
        // "/" shares a key with "?". A missed Shift is a typing slip too.
        if (question >= 0 && source[at] == '/' && m.piece(typed) == "/" && at > 0 && lettered(source, at - 1) &&
            (at + 1 == source.size() || blank(source[at + 1])) &&
            accept(context, "/", "?", nullptr, logits[question] - logits[typed])) {
            found.push_back({int(at), int(at + 1), int(result.size()), int(result.size() + 1),
                             logits[question] - logits[typed]});
            result += '?';
            ++at;
            draft = rest(at);
            next = 0;
            if (!submit({question}, draft)) return -3;
            base = 0;
            continue;
        }
        // Copying the typed text is the default. The model needs a margin to
        // change a word and can never cut the sentence short.
        if (choice == typed || logits[choice] - logits[typed] < bias) { copy(); continue; }

        // Find the whole typed word around the disagreement.
        size_t begin = at, made = result.size();
        const bool gap = blank(source[at]);
        if (gap) {
            while (begin < source.size() && blank(source[begin])) ++begin;
        } else {
            while (begin > 0 && !blank(source[begin - 1])) --begin;
            while (made > 0 && !blank(result[made - 1])) --made;
        }
        size_t after = wordEnd(at);
        while (after > begin && !lettered(source, after - 1)) --after;
        if (after <= at || begin >= after) { copy(); continue; } // only punctuation left
        std::string word = source.substr(begin, after - begin);
        // Punctuation can touch a word on either side: "(maybe", "him/her".
        std::string whole, before; // `before` is punctuation the model writes first
        if (!accept(context, word.c_str(), nullptr, nullptr, 0)) {
            size_t first = std::max(at, begin);
            while (first < after && !lettered(source, first)) ++first;
            size_t left = first, right = first;
            while (left > begin && lettered(source, left - 1)) --left;
            while (right < after && lettered(source, right)) ++right;
            if (left == right) { locked = after; copy(); continue; }
            size_t end = after;
            while (end < source.size() && !blank(source[end])) ++end;
            whole = source.substr(begin, end - begin);
            word = source.substr(left, right - left);
            after = right;
            if (whole == word || !accept(context, word.c_str(), nullptr, whole.c_str(), 0)) { locked = after; copy(); continue; }
            if (left > at) before = source.substr(at, left - at);
            made = left > at ? result.size() + before.size() : result.size() - (at - left);
            begin = left;
        }
        auto allow = [&](const std::string &from, const std::string &to, float gain) {
            return accept(context, from.c_str(), to.c_str(), whole.empty() ? nullptr : whole.c_str(), gain);
        };
        if (++spent > 32 || int(found.size()) >= maxEdits) return -5;

        // Prefer the model's favorite word among believable corrections.
        const bool part = !whole.empty();
        const std::string kept = gap || made >= result.size() ? "" : result.substr(made);
        std::vector<std::pair<float, llama_token>> options;
        const float floor = logits[typed] + bias;
        for (llama_token t = 0; t < m.vocabulary; ++t) if (logits[t] >= floor) options.push_back({logits[t], t});
        const size_t shown = std::min<size_t>(options.size(), 24);
        std::partial_sort(options.begin(), options.begin() + shown, options.end(), std::greater<>());
        float gain = logits[choice] - logits[typed];
        bool settled = false;
        for (size_t i = 0; i < shown && !settled; ++i) {
            const std::string p = m.piece(options[i].second);
            if (p.empty() || (gap && !blank(p[0]))) continue;
            if (part && (p.size() <= before.size() || p.compare(0, before.size(), before) != 0)) continue;
            const float g = options[i].first - logits[typed];
            if (!allow(word, part ? kept + p.substr(before.size()) : gap ? trimmed(p) : kept + p, g)) continue;
            choice = options[i].second;
            gain = g;
            settled = true;
        }
        if (!settled && (llama_vocab_is_eog(m.vocab, choice) || m.piece(choice).empty())) {
            locked = after; copy(); continue;
        }
        const std::string opening = m.piece(choice);
        if (part && (opening.size() <= before.size() || opening.compare(0, before.size(), before) != 0)) {
            locked = after; copy(); continue;
        }
        size_t from = begin;
        if (part) {
            // Only this part changes. The punctuation around it stays.
        } else if (gap && !blank(opening[0])) {
            // The model joins the next word to the previous one.
            from = at;
            while (from > 0 && !blank(source[from - 1])) --from;
            while (made > 0 && !blank(result[made - 1])) --made;
        } else if (gap) made = result.size() + 1;

        // Most words are a single token, so guess that the sentence resumes
        // right after this one and check the guess in the same pass.
        const size_t savedResult = result.size(), savedAt = at;
        const int savedPast = m.past;
        const Tokens guess = rest(after);
        size_t resume = after;
        llama_token then = 0;
        bool ended = false;
        for (int pieces = 0; pieces < 10 && !ended; ++pieces) {
            result += m.piece(choice);
            if (!submit({choice}, guess)) return -3;
            const float *follow = llama_get_logits_ith(m.context, 0);
            if (!follow) return -4;
            then = m.best(follow);
            const std::string p = m.piece(then);
            ended = llama_vocab_is_eog(m.vocab, then) || p.empty() || !lettered(p, 0);
            choice = then;
            // "inthe": the model writes the first half, so let it finish.
            const std::string made1 = result.substr(made);
            if (ended && blank(p.empty() ? 'x' : p[0]) && made1.size() < word.size() && word.compare(0, made1.size(), made1) == 0 &&
                !allow(word, made1, gain)) ended = false;
        }
        // The model can also finish the previous word: "b emore", "i' not".
        if (ended && !part && from < at && (found.empty() || found.back().end <= int(from)) &&
            allow(source.substr(from, at - from), result.substr(made), gain)) {
            found.push_back({int(from), int(at), int(made), int(result.size()), gain});
            if (!resumeAt(at)) return -3;
            continue;
        }
        bool direct = guess.empty() || guess[0] == then;
        if (ended && !direct && !part) {
            // Two typed words can become one: "issue s are" to "issues are".
            size_t further = wordEnd(after);
            while (further > after && !lettered(source, further - 1)) --further;
            const Tokens option = rest(further);
            if (further > after && blank(source[after]) && (option.empty() ? llama_vocab_is_eog(m.vocab, then) : option[0] == then) &&
                allow(source.substr(from, further - from), result.substr(made), gain)) {
                found.push_back({int(from), int(further), int(made), int(result.size()), gain});
                if (!resumeAt(further)) return -3;
                continue;
            }
        }
        word = source.substr(from, resume - from);
        const bool clear = found.empty() || found.back().end <= int(from);
        if (ended && clear && allow(word, result.substr(made), gain)) {
            found.push_back({int(from), int(resume), int(made), int(result.size()), gain});
            at = resume;
            draft = guess;
            next = 0;
            base = 0;
            continue;
        }
        // Keep the typed word when the replacement is not a typing slip.
        result.resize(savedResult);
        m.past = savedPast;
        locked = after;
        if (!resumeAt(savedAt)) return -3;
    }
    if (int(result.size()) >= capacity) return -6;
    std::memcpy(output, result.c_str(), result.size() + 1);
    std::copy(found.begin(), found.end(), edits);
    return int(found.size());
}

int32_t typo_model_compare(TypoModel *model, int32_t language, const char *before, const char *text, const char *suffix,
                           const char *start, const char *const *options, int32_t count, bool ends, float *scores) {
    std::lock_guard<std::mutex> guard(accessLock);
    if (!model || !text || !start || count < 1 || count >= width) return -1;
    TypoModel &m = *model;
    if (!m.speak(language)) return -2;
    const Tokens turn = m.tokenize("<turn|>", false, true);
    std::vector<Tokens> rows;
    for (int i = 0; i < count; ++i) {
        rows.push_back(m.tokenize(std::string(start) + options[i], false, false));
        if (ends) rows.back().insert(rows.back().end(), turn.begin(), turn.end());
        if (rows.back().empty()) return -2;
    }
    // The options share their beginning. Decode the shared part once.
    size_t shared = 0;
    while (std::all_of(rows.begin(), rows.end(), [&](const Tokens &r) { return shared < r.size() && r[shared] == rows[0][shared]; })) ++shared;
    auto *memory = llama_get_memory(m.context);
    const std::string paragraph = before ? before : "";
    const int source = suffix ? m.home() : reading;
    int past = 0; // tokens before the options
    int last = 0;
    if (suffix) {
        Tokens lead = m.question(paragraph, text, suffix);
        lead.insert(lead.end(), rows[0].begin(), rows[0].begin() + shared);
        lead.erase(lead.begin(), lead.begin() + m.reuse(lead));
        last = int(lead.size()) - 1;
        if (!m.decode(lead, true)) return -3;
        past = m.past += int(lead.size());
    } else {
        // A first word needs some text before it, or its score is chance.
        Tokens lead = m.tokenize((paragraph.empty() ? m.openings[language] : paragraph) + "\n", true, true);
        lead.insert(lead.end(), rows[0].begin(), rows[0].begin() + shared);
        if (lead.empty()) return -2;
        size_t same = 0;
        while (same < m.plain.size() && same + 1 < lead.size() && m.plain[same] == lead[same]) ++same;
        last = int(lead.size() - same) - 1;
        m.plain.clear();
        if (!m.write(reading, int(same), Tokens(lead.begin() + same, lead.end()), false, true)) return -3;
        past = int(lead.size());
        m.plain = std::move(lead);
    }
    const float *logits = llama_get_logits_ith(m.context, last);
    if (!logits) return -4;
    for (int i = 0; i < count; ++i) scores[i] = shared < rows[i].size() ? m.chance(logits, rows[i][shared]) : 0;

    llama_batch_ext_clear(m.batch);
    std::vector<std::pair<int, int>> places; // batch row, option
    int total = 0;
    for (int i = 0; i < count; ++i) total += int(rows[i].size() - shared);
    if (total > 1024 || m.prefixes[0] + m.prefixes[1] + m.prefixes[2] + int(m.cells.size() + m.plain.size()) + total > int(llama_n_ctx(m.context))) return -5;
    for (int i = 0; i < count; ++i) {
        if (rows[i].size() < shared + 2) continue;
        llama_memory_seq_cp(memory, source, i + 1, 0, -1);
        for (size_t k = shared; k + 1 < rows[i].size(); ++k) {
            llama_pos position = past + int(k - shared);
            int index = llama_batch_ext_add_token(m.batch, i + 1, rows[i][k]);
            if (index < 0 || !llama_batch_ext_set_pos(m.batch, index, &position) ||
                !llama_batch_ext_set_output_logits(m.batch, index, true)) return -3;
            places.push_back({index, i});
        }
    }
    int problem = places.empty() ? 0 : llama_process(m.context, LLAMA_PROCESS_TYPE_DECODE, m.batch);
    if (problem == 0) {
        std::vector<size_t> next(count, shared + 1);
        for (auto [index, i] : places) {
            const float *row = llama_get_logits_ith(m.context, index);
            if (!row) { problem = 1; break; }
            scores[i] += m.chance(row, rows[i][next[i]++]);
        }
    }
    for (int i = 0; i < count; ++i) llama_memory_seq_rm(memory, i + 1, -1, -1);
    return problem == 0 ? 0 : -3;
}

// Real words that look out of place: "I ant you to do it". One pass over the
// plain sentence shows how likely each typed word was, and which likelier
// words are one slip away from it.
int32_t typo_model_odd(TypoModel *model, int32_t language, const char *before, const char *text, const int32_t *starts, const int32_t *ends,
                       int32_t count, float margin, float floor, TypoOdd found, void *context, float *scores) {
    std::lock_guard<std::mutex> guard(accessLock);
    if (!model || !text || !*text || !found || count < 1) return -1;
    TypoModel &m = *model;
    if (!m.speak(language)) return -2;
    const std::string source(text), paragraph = before ? before : "";
    Tokens lead = m.tokenize((paragraph.empty() ? m.openings[language] : paragraph) + "\n", true, true);
    const Tokens body = m.tokenize(source, false, false);
    if (lead.empty() || body.empty()) return -2;
    const int own = int(lead.size());
    lead.insert(lead.end(), body.begin(), body.end());
    std::vector<size_t> at(body.size() + 1, 0); // where each token starts
    for (size_t k = 0; k < body.size(); ++k) at[k + 1] = at[k] + m.piece(body[k]).size();
    if (at.back() != source.size()) return -4;
    // Nothing before the first word in question needs another look.
    int first = own;
    while (first < int(lead.size()) && at[first - own + 1] < size_t(std::max(0, starts[0] - 1))) ++first;
    size_t same = 0;
    while (same < m.plain.size() && int(same) + 1 < first && m.plain[same] == lead[same]) ++same;
    m.plain.clear();
    if (!m.write(reading, int(same), Tokens(lead.begin() + same, lead.end()), true, true)) return -3;
    // Letters, not bytes: "ä" is one letter.
    auto letters = [](const std::string &s) {
        std::vector<std::string> row;
        for (size_t i = 0; i < s.size();) {
            const unsigned char c = s[i];
            const size_t n = c < 0x80 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4;
            row.push_back(s.substr(i, n));
            i += n;
        }
        return row;
    };
    // A swap, a missing letter, an extra letter or another letter.
    auto close = [](const std::vector<std::string> &a, const std::vector<std::string> &b) {
        if (a.size() > b.size() + 1 || b.size() > a.size() + 1) return false;
        size_t i = 0, j = 0;
        while (i < a.size() && i < b.size() && a[i] == b[i]) ++i;
        while (j < a.size() - i && j < b.size() - i && a[a.size() - 1 - j] == b[b.size() - 1 - j]) ++j;
        const size_t left = a.size() - i - j, right = b.size() - i - j;
        if (left <= 1 && right <= 1) return left + right > 0;
        return left == 2 && right == 2 && a[i] == b[i + 1] && a[i + 1] == b[i];
    };
    for (int i = 0; i < count; ++i) {
        scores[i] = 1; // unknown
        const size_t start = starts[i], end = ends[i], from = start > 0 && source[start - 1] == ' ' ? start - 1 : start;
        const size_t k = std::lower_bound(at.begin(), at.end(), from) - at.begin();
        if (k >= body.size() || at[k] != from || own + int(k) - 1 < int(same)) continue;
        float total = 0;
        size_t j = k;
        for (; j < body.size() && at[j] < end; ++j) {
            const float *row = llama_get_logits_ith(m.context, own - 1 - int(same) + int(j));
            if (!row) return -4;
            total += m.chance(row, body[j]);
        }
        scores[i] = total;
        const float *row = llama_get_logits_ith(m.context, own - 1 - int(same) + int(k));
        const float base = m.chance(row, body[k]) - row[body[k]], least = std::max(floor, total + margin) - base;
        const std::vector<std::string> typed = letters(source.substr(start, end - start));
        for (llama_token t = 0; t < m.vocabulary; ++t) {
            if (row[t] < least) continue;
            std::string p = m.piece(t);
            if (p.empty() || (from < start) != (p[0] == ' ')) continue;
            if (from < start) p.erase(0, 1);
            if (p.empty() || p.size() > typed.size() * 4 + 4 || !close(typed, letters(p))) continue;
            found(context, i, p.c_str(), row[t] + base);
        }
    }
    m.plain = std::move(lead);
    return 0;
}
