#include "rabbit_engine.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstring>

#include "llama.h"
#include "ggml-backend.h"

namespace rabbit {

namespace {

using Clock = std::chrono::steady_clock;

double ms_since(Clock::time_point t0) {
    return std::chrono::duration<double, std::milli>(Clock::now() - t0).count();
}

std::string json_escape(const std::string & s) {
    std::string o;
    o.reserve(s.size() + 8);
    for (unsigned char c : s) {
        switch (c) {
            case '"':  o += "\\\""; break;
            case '\\': o += "\\\\"; break;
            case '\n': o += "\\n";  break;
            case '\r': o += "\\r";  break;
            case '\t': o += "\\t";  break;
            default:
                if (c < 0x20) {
                    char b[8];
                    snprintf(b, sizeof b, "\\u%04x", c);
                    o += b;
                } else {
                    o += static_cast<char>(c);
                }
        }
    }
    return o;
}

bool abort_cb(void * data) {
    return static_cast<std::atomic<bool> *>(data)->load();
}

}  // namespace

std::string take_valid_utf8(std::string & pending) {
    static const char kReplacement[] = "\xEF\xBF\xBD";
    std::string out;
    out.reserve(pending.size());
    const size_t n = pending.size();
    size_t i = 0;
    while (i < n) {
        const unsigned char c = static_cast<unsigned char>(pending[i]);
        size_t need = 0;
        if (c < 0x80) need = 1;
        else if (c >= 0xC2 && c <= 0xDF) need = 2;
        else if (c >= 0xE0 && c <= 0xEF) need = 3;
        else if (c >= 0xF0 && c <= 0xF4) need = 4;
        if (need == 0) {  // stray continuation byte or invalid lead byte
            out += kReplacement;
            ++i;
            continue;
        }
        size_t k = 1;
        while (k < need && i + k < n && (static_cast<unsigned char>(pending[i + k]) & 0xC0) == 0x80) ++k;
        if (k == need) {
            out.append(pending, i, need);
            i += need;
        } else if (i + k == n) {
            break;  // incomplete but so far valid: wait for the next piece
        } else {
            out += kReplacement;  // truncated sequence followed by something else
            ++i;
        }
    }
    pending.erase(0, i);
    return out;
}

std::string Stats::to_json() const {
    char buf[512];
    const double tps = gen_ms > 0 ? gen_tokens * 1000.0 / gen_ms : 0.0;
    const double pps = prompt_ms > 0 ? (prompt_tokens - reused_tokens) * 1000.0 / prompt_ms : 0.0;
    snprintf(buf, sizeof buf,
             "{\"promptTokens\":%d,\"reusedTokens\":%d,\"genTokens\":%d,\"droppedMessages\":%d,"
             "\"promptMs\":%.1f,\"genMs\":%.1f,\"tokensPerSecond\":%.2f,\"promptTokensPerSecond\":%.2f,"
             "\"stopReason\":\"%s\"}",
             prompt_tokens, reused_tokens, gen_tokens, dropped_msgs, prompt_ms, gen_ms, tps, pps, stop_reason.c_str());
    return buf;
}

void Engine::global_init(const std::string & backend_dir) {
    static bool done = false;
    if (done) return;
    done = true;
    if (!backend_dir.empty()) {
        // GGML_BACKEND_DL builds ship one CPU library per ARM feature level (dotprod, i8mm, SVE...);
        // this loads the best one the phone supports.
        ggml_backend_load_all_from_path(backend_dir.c_str());
    }
    llama_backend_init();
}

std::string Engine::system_info() {
    return llama_print_system_info();
}

Engine::~Engine() { unload(); }

void Engine::unload() {
    if (ctx_) llama_free(ctx_);
    if (model_) llama_model_free(model_);
    ctx_ = nullptr;
    model_ = nullptr;
    cached_.clear();
}

bool Engine::load(const LoadParams & p, std::string & err) {
    unload();
    params_ = p;

    llama_model_params mp = llama_model_default_params();
    mp.n_gpu_layers = 0;                    // CPU inference
    mp.load_mode    = LLAMA_LOAD_MODE_MMAP; // weights stay in the page cache, not anonymous RAM
    model_ = llama_model_load_from_file(p.path.c_str(), mp);
    if (!model_) {
        err = "Couldn't load the model file. It may be damaged or not a GGUF model.";
        return false;
    }

    const int n_train = llama_model_n_ctx_train(model_);
    int n_ctx = std::max(256, p.n_ctx);
    if (n_train > 0) n_ctx = std::min(n_ctx, n_train);
    params_.n_ctx = n_ctx;

    auto make_ctx = [&](bool quant_kv) {
        llama_context_params cp = llama_context_default_params();
        cp.n_ctx           = static_cast<uint32_t>(n_ctx);
        cp.n_batch         = static_cast<uint32_t>(std::max(32, p.n_batch));
        cp.n_ubatch        = cp.n_batch;
        cp.n_seq_max       = 1;
        cp.n_threads       = std::max(1, p.n_threads);
        cp.n_threads_batch = std::max(1, p.n_threads_batch);
        cp.no_perf         = true;
        cp.abort_callback      = abort_cb;
        cp.abort_callback_data = &cancel_;
        if (quant_kv) {
            // Quantized V cache needs flash attention; AUTO enables it where the backend supports it.
            cp.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_AUTO;
            cp.type_k = GGML_TYPE_Q8_0;
            cp.type_v = GGML_TYPE_Q8_0;
        }
        return llama_init_from_model(model_, cp);
    };

    ctx_ = p.quantize_kv ? make_ctx(true) : nullptr;
    kv_quantized_ = ctx_ != nullptr;
    if (!ctx_) ctx_ = make_ctx(false);  // fall back to an F16 KV cache
    if (!ctx_) {
        err = "Not enough memory to start the model with a " + std::to_string(n_ctx) + "-token context.";
        llama_model_free(model_);
        model_ = nullptr;
        return false;
    }
    cached_.clear();
    return true;
}

std::string Engine::describe() const {
    if (!model_) return "{}";
    char desc[256] = {0};
    llama_model_desc(model_, desc, sizeof desc);
    char buf[1024];
    snprintf(buf, sizeof buf,
             "{\"description\":\"%s\",\"parameters\":%llu,\"sizeBytes\":%llu,\"contextLength\":%d,"
             "\"trainContextLength\":%d,\"threads\":%d,\"batchThreads\":%d,\"kvCache\":\"%s\"}",
             json_escape(desc).c_str(), static_cast<unsigned long long>(llama_model_n_params(model_)),
             static_cast<unsigned long long>(llama_model_size(model_)), params_.n_ctx, llama_model_n_ctx_train(model_),
             params_.n_threads, params_.n_threads_batch, kv_quantized_ ? "q8_0" : "f16");
    return buf;
}

void Engine::reset_cache() {
    if (ctx_) llama_memory_clear(llama_get_memory(ctx_), true);
    cached_.clear();
}

bool Engine::format_prompt(const std::vector<ChatMessage> & msgs, std::string & out) const {
    std::vector<llama_chat_message> chat;
    chat.reserve(msgs.size());
    size_t total = 0;
    for (const auto & m : msgs) {
        chat.push_back({m.role.c_str(), m.content.c_str()});
        total += m.content.size() + m.role.size();
    }
    const char * tmpl = llama_model_chat_template(model_, nullptr);
    std::vector<char> buf(total * 2 + 1024);
    for (const char * t : {tmpl, static_cast<const char *>("chatml")}) {
        if (t == nullptr) continue;
        int n = llama_chat_apply_template(t, chat.data(), chat.size(), true, buf.data(), static_cast<int32_t>(buf.size()));
        if (n > static_cast<int>(buf.size())) {
            buf.resize(static_cast<size_t>(n) + 1);
            n = llama_chat_apply_template(t, chat.data(), chat.size(), true, buf.data(), static_cast<int32_t>(buf.size()));
        }
        if (n >= 0) {
            out.assign(buf.data(), static_cast<size_t>(n));
            return true;
        }
        // The model's template isn't one llama.cpp recognises: fall back to ChatML.
    }
    return false;
}

bool Engine::tokenize(const std::string & text, std::vector<int32_t> & out) const {
    const llama_vocab * vocab = llama_model_get_vocab(model_);
    int n = -llama_tokenize(vocab, text.c_str(), static_cast<int32_t>(text.size()), nullptr, 0, true, true);
    if (n <= 0) return false;
    out.resize(static_cast<size_t>(n));
    if (llama_tokenize(vocab, text.c_str(), static_cast<int32_t>(text.size()), out.data(), n, true, true) < 0) return false;
    // Templates that write their own BOS (e.g. Llama 3) would otherwise get two.
    const llama_token bos = llama_vocab_bos(vocab);
    if (out.size() >= 2 && out[0] == bos && out[1] == bos) out.erase(out.begin());
    return true;
}

// Evaluates tokens[start..] at positions n_past.. in chunks of n_batch. Only the last
// token of the whole range produces logits.
bool Engine::eval(const std::vector<int32_t> & tokens, int start, int n_past, std::string & err) {
    const int n_batch = static_cast<int>(llama_n_batch(ctx_));
    llama_batch_ext * batch = llama_batch_ext_init(ctx_);
    if (!batch) {
        err = "Couldn't allocate an inference batch.";
        return false;
    }
    const int end = static_cast<int>(tokens.size());
    bool ok = true;
    for (int i = start; i < end && ok; i += n_batch) {
        const int n = std::min(n_batch, end - i);
        llama_batch_ext_clear(batch);
        for (int j = 0; j < n; ++j) {
            const int32_t idx = llama_batch_ext_add_token(batch, 0, tokens[static_cast<size_t>(i + j)]);
            if (idx < 0) {
                err = "Inference batch overflow.";
                ok = false;
                break;
            }
            const llama_pos pos = n_past + (i - start) + j;
            llama_batch_ext_set_pos(batch, idx, &pos);
            if (i + j == end - 1) llama_batch_ext_set_output_logits(batch, idx, true);
        }
        if (!ok) break;
        const int32_t rc = llama_process(ctx_, LLAMA_PROCESS_TYPE_DECODE, batch);
        if (rc == 0) {
            cached_.insert(cached_.end(), tokens.begin() + i, tokens.begin() + i + n);
        } else {
            err = rc == 2 ? "cancelled" : (rc == 1 ? "context" : "Inference failed (code " + std::to_string(rc) + ").");
            ok = false;
        }
    }
    llama_batch_ext_free(batch);
    return ok;
}

bool Engine::chat(const std::vector<ChatMessage> & input, const GenParams & g, const TextCallback & on_text, Stats & st,
                  std::string & err) {
    st = Stats{};
    if (!ctx_) {
        err = "The model isn't loaded.";
        return false;
    }
    if (input.empty()) {
        err = "Nothing to answer.";
        return false;
    }
    cancel_.store(false);

    const int n_ctx = static_cast<int>(llama_n_ctx(ctx_));
    const int reserve = std::max(64, std::min(g.max_tokens, n_ctx / 2));
    const int budget = n_ctx - reserve;

    // 1. Format the conversation and fit it into the context window: drop the oldest turns
    //    first (never the system prompt or the latest message), then trim the latest message.
    std::vector<ChatMessage> msgs = input;
    std::vector<int32_t> tokens;
    for (int guard = 0; guard < 4096; ++guard) {
        std::string prompt;
        if (!format_prompt(msgs, prompt)) {
            err = "This model has no usable chat template.";
            return false;
        }
        if (!tokenize(prompt, tokens)) {
            err = "Couldn't tokenize the message.";
            return false;
        }
        if (static_cast<int>(tokens.size()) <= budget) break;
        size_t drop = msgs.size();
        for (size_t i = 0; i + 1 < msgs.size(); ++i) {
            if (msgs[i].role != "system") {
                drop = i;
                break;
            }
        }
        if (drop < msgs.size()) {
            msgs.erase(msgs.begin() + static_cast<long>(drop));
            st.dropped_msgs++;
            continue;
        }
        // Only the system prompt and the latest message are left: keep the end of the latest
        // message (where the question usually is).
        std::string & last = msgs.back().content;
        const double keep = std::max(0.1, 0.9 * budget / static_cast<double>(tokens.size()));
        const size_t new_len = static_cast<size_t>(last.size() * keep);
        if (new_len < 16 || new_len >= last.size()) {
            err = "The message is too long for the on-device model's context window.";
            return false;
        }
        size_t cut = last.size() - new_len;
        while (cut < last.size() && (static_cast<unsigned char>(last[cut]) & 0xC0) == 0x80) ++cut;  // UTF-8 boundary
        last = "…" + last.substr(cut);
    }
    st.prompt_tokens = static_cast<int>(tokens.size());

    // 2. Prompt caching: keep the KV entries shared with the previous turn.
    size_t common = 0;
    while (common < cached_.size() && common < tokens.size() && cached_[common] == tokens[common]) ++common;
    if (common == tokens.size()) --common;  // re-evaluate the last token to get fresh logits
    if (common < cached_.size()) {
        if (llama_memory_seq_rm(llama_get_memory(ctx_), 0, static_cast<llama_pos>(common), -1)) {
            cached_.resize(common);
        } else {
            reset_cache();
            common = 0;
        }
    }
    st.reused_tokens = static_cast<int>(common);

    const auto t_prompt = Clock::now();
    if (!eval(tokens, static_cast<int>(common), static_cast<int>(common), err)) {
        reset_cache();
        if (err == "cancelled") {
            err.clear();
            st.stop_reason = "cancelled";
            st.prompt_ms = ms_since(t_prompt);
            return true;
        }
        return false;
    }
    st.prompt_ms = ms_since(t_prompt);

    // 3. Sampling chain: repetition penalty -> top-k -> top-p -> min-p -> temperature -> draw.
    const llama_vocab * vocab = llama_model_get_vocab(model_);
    llama_sampler_chain_params sp = llama_sampler_chain_default_params();
    sp.no_perf = true;
    llama_sampler * smpl = llama_sampler_chain_init(sp);
    if (g.repeat_penalty > 1.0f) {
        llama_sampler_chain_add(smpl, llama_sampler_init_penalties(llama_vocab_n_tokens(vocab), 64, g.repeat_penalty, 0.0f, 0.0f));
    }
    if (g.temperature <= 0.0f) {
        llama_sampler_chain_add(smpl, llama_sampler_init_greedy());
    } else {
        if (g.top_k > 0) llama_sampler_chain_add(smpl, llama_sampler_init_top_k(g.top_k));
        if (g.top_p < 1.0f) llama_sampler_chain_add(smpl, llama_sampler_init_top_p(g.top_p, 1));
        if (g.min_p > 0.0f) llama_sampler_chain_add(smpl, llama_sampler_init_min_p(g.min_p, 1));
        llama_sampler_chain_add(smpl, llama_sampler_init_temp(g.temperature));
        llama_sampler_chain_add(smpl, llama_sampler_init_dist(g.seed));
    }

    // 4. Generate, streaming whole UTF-8 characters.
    const auto t_gen = Clock::now();
    std::string pending;
    st.stop_reason = "length";
    bool ok = true;
    for (int i = 0; i < g.max_tokens; ++i) {
        if (cancel_.load()) {
            st.stop_reason = "cancelled";
            break;
        }
        if (static_cast<int>(cached_.size()) >= n_ctx) {
            st.stop_reason = "context";
            break;
        }
        const llama_token tok = llama_sampler_sample(smpl, ctx_, -1);
        if (llama_vocab_is_eog(vocab, tok)) {
            st.stop_reason = "eos";
            break;
        }
        char piece[256];
        const int n = llama_token_to_piece(vocab, tok, piece, sizeof piece, 0, false);
        if (n > 0) pending.append(piece, static_cast<size_t>(n));
        st.gen_tokens++;

        const std::string ready = take_valid_utf8(pending);
        if (!ready.empty()) {
            const bool keep_going = on_text(ready);
            if (!keep_going) {
                st.stop_reason = "cancelled";
                break;
            }
        }

        std::vector<int32_t> one{tok};
        if (!eval(one, 0, static_cast<int>(cached_.size()), err)) {
            if (err == "cancelled" || err == "context") {
                st.stop_reason = err;
                err.clear();
                reset_cache();
            } else {
                ok = false;
            }
            break;
        }
    }
    // A character still incomplete when generation ends can never be completed: drop it.
    st.gen_ms = ms_since(t_gen);
    llama_sampler_free(smpl);
    return ok;
}

}  // namespace rabbit
