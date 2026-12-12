// Rabbit AI on-device inference engine.
//
// A small C++ wrapper around llama.cpp that the JNI bridge (rabbit_jni.cpp) exposes to Kotlin.
// It has no JNI or Android dependencies, so it also builds on a desktop for tests
// (see app/native/test/engine_test.cpp).
#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

struct llama_model;
struct llama_context;
struct llama_sampler;

namespace rabbit {

struct LoadParams {
    std::string path;          // GGUF file on local storage (memory-mapped, not copied into RAM)
    int  n_ctx           = 2048;
    int  n_threads       = 4;  // generation threads (big cores)
    int  n_threads_batch = 4;  // prompt-processing threads
    int  n_batch         = 256;
    bool quantize_kv     = true;  // Q8_0 KV cache: roughly halves KV-cache RAM vs F16
};

struct GenParams {
    float    temperature    = 0.7f;
    float    top_p          = 0.9f;
    int      top_k          = 40;
    float    min_p          = 0.05f;
    float    repeat_penalty = 1.1f;
    int      max_tokens     = 512;
    uint32_t seed           = 0xFFFFFFFF;  // LLAMA_DEFAULT_SEED = random
};

struct ChatMessage {
    std::string role;     // system | user | assistant
    std::string content;
};

struct Stats {
    int    prompt_tokens  = 0;  // tokens in the formatted prompt
    int    reused_tokens  = 0;  // prompt tokens served from the KV cache (prompt caching)
    int    gen_tokens     = 0;
    int    dropped_msgs   = 0;  // oldest messages left out to fit the context window
    double prompt_ms      = 0;
    double gen_ms         = 0;
    std::string stop_reason;    // eos | length | cancelled | context
    std::string to_json() const;
};

// Called with complete UTF-8 text as it is generated. Return false to stop.
using TextCallback = std::function<bool(const std::string &)>;

class Engine {
public:
    Engine() = default;
    ~Engine();
    Engine(const Engine &) = delete;
    Engine & operator=(const Engine &) = delete;

    // Process-wide setup. backend_dir: folder with ggml CPU-variant libraries (Android
    // nativeLibraryDir), or empty when the backends are linked in statically.
    static void global_init(const std::string & backend_dir);
    static std::string system_info();

    bool load(const LoadParams & p, std::string & err);
    void unload();
    bool loaded() const { return ctx_ != nullptr; }

    // Formats [messages] with the model's chat template, generates a reply and streams it.
    // Re-uses the KV cache for the prompt prefix shared with the previous call.
    bool chat(const std::vector<ChatMessage> & messages, const GenParams & g, const TextCallback & on_text, Stats & stats,
              std::string & err);

    // Thread-safe: stops prompt processing or generation as soon as possible.
    void cancel() { cancel_.store(true); }

    // JSON with model description, parameter count, file size and context settings.
    std::string describe() const;

private:
    bool format_prompt(const std::vector<ChatMessage> & msgs, std::string & out) const;
    bool tokenize(const std::string & text, std::vector<int32_t> & out) const;
    bool eval(const std::vector<int32_t> & tokens, int start, int n_past, std::string & err);
    void reset_cache();

    llama_model *   model_ = nullptr;
    llama_context * ctx_   = nullptr;
    LoadParams      params_;
    bool            kv_quantized_ = false;
    std::vector<int32_t> cached_;  // tokens currently in the KV cache (sequence 0)
    std::atomic<bool> cancel_{false};
};

// Removes and returns the longest valid UTF-8 prefix of [pending]. Invalid bytes become U+FFFD;
// an incomplete character at the end stays in [pending] until the next token completes it.
// Token pieces can split multi-byte characters (Hindi, Telugu, emoji...), so the stream is
// re-assembled here before it reaches Java.
std::string take_valid_utf8(std::string & pending);

}  // namespace rabbit
