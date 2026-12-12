// Desktop test for the on-device engine (the same C++ that runs inside the APK).
//
//   cmake -S app/native/test -B build/native-test -DCMAKE_BUILD_TYPE=Release
//   cmake --build build/native-test -j
//   build/native-test/engine_test path/to/model.gguf
//
// Checks: load, chat-template formatting, streaming, prompt-cache reuse across turns,
// cancellation from another thread, context-window fitting and UTF-8 chunking.
#include <atomic>
#include <chrono>
#include <cstdio>
#include <string>
#include <thread>

#include "rabbit_engine.h"

#define CHECK(cond, ...)                                   \
    do {                                                   \
        if (!(cond)) {                                     \
            fprintf(stderr, "FAIL %s:%d: ", __FILE__, __LINE__); \
            fprintf(stderr, __VA_ARGS__);                  \
            fputc('\n', stderr);                           \
            return 1;                                      \
        }                                                  \
    } while (0)

static bool valid_utf8(const std::string & s) {
    size_t i = 0;
    while (i < s.size()) {
        const unsigned char c = static_cast<unsigned char>(s[i]);
        int n = c < 0x80 ? 1 : (c >> 5) == 6 ? 2 : (c >> 4) == 14 ? 3 : (c >> 3) == 30 ? 4 : 0;
        if (n == 0 || i + n > s.size()) return false;
        for (int k = 1; k < n; ++k)
            if ((static_cast<unsigned char>(s[i + k]) & 0xC0) != 0x80) return false;
        i += n;
    }
    return true;
}

int main(int argc, char ** argv) {
    // take_valid_utf8 unit checks (no model needed).
    auto take = [](std::string pending, std::string & rest) {
        std::string out = rabbit::take_valid_utf8(pending);
        rest = pending;
        return out;
    };
    std::string rest;
    CHECK(take("abc", rest) == "abc" && rest.empty(), "ascii");
    CHECK(take("a\xE0\xA4", rest) == "a" && rest == "\xE0\xA4", "cut Devanagari kept for later");
    CHECK(take("a\xE0\xA4\x85", rest) == "a\xE0\xA4\x85" && rest.empty(), "full Devanagari");
    CHECK(take("\xF0\x9F\x98", rest).empty() && rest.size() == 3, "cut emoji kept for later");
    CHECK(take("\xF0\x9F\x98\x80", rest) == "\xF0\x9F\x98\x80", "full emoji");
    CHECK(take("\x80x", rest) == "\xEF\xBF\xBDx" && rest.empty(), "stray continuation byte replaced");
    CHECK(take("\xE0x", rest) == "\xEF\xBF\xBDx" && rest.empty(), "truncated sequence replaced");
    CHECK(valid_utf8(take("\xFF\xC0\xF5ok", rest)) && rest.empty(), "invalid leads replaced");
    printf("utf8 ok\n");
    if (argc < 2) {
        printf("no model given: skipped inference tests\n");
        return 0;
    }

    rabbit::Engine::global_init("");
    rabbit::Engine e;
    rabbit::LoadParams lp;
    lp.path = argv[1];
    lp.n_ctx = 512;
    lp.n_threads = 2;
    lp.n_threads_batch = 2;
    lp.n_batch = 64;
    std::string err;
    CHECK(e.load(lp, err), "load: %s", err.c_str());
    printf("describe: %s\n", e.describe().c_str());

    rabbit::GenParams g;
    g.max_tokens = 24;
    g.seed = 42;

    // 1. Streaming.
    std::vector<rabbit::ChatMessage> msgs = {
        {"system", "You are Rabbit AI, a helpful assistant running offline on a phone."},
        {"user", "Say hello in Hindi: नमस्ते"},
    };
    std::string out;
    int chunks = 0;
    bool bad_chunk = false;
    rabbit::Stats st;
    CHECK(e.chat(msgs, g, [&](const std::string & t) { out += t; ++chunks; bad_chunk |= !valid_utf8(t); return true; }, st, err),
          "chat: %s", err.c_str());
    printf("turn 1: %s, %d chunks\n", st.to_json().c_str(), chunks);
    CHECK(!bad_chunk, "a streamed chunk was not valid UTF-8");
    CHECK(st.gen_tokens > 0, "no tokens generated");
    CHECK(st.reused_tokens == 0, "first turn cannot reuse cache");
    CHECK(valid_utf8(out), "output not utf8");

    // 2. Prompt cache: the second turn shares the system prompt + first exchange.
    msgs.push_back({"assistant", out});
    msgs.push_back({"user", "And in Telugu?"});
    std::string out2;
    CHECK(e.chat(msgs, g, [&](const std::string & t) { out2 += t; return true; }, st, err), "chat 2: %s", err.c_str());
    printf("turn 2: %s\n", st.to_json().c_str());
    CHECK(st.reused_tokens > 10, "expected prompt-cache reuse, got %d", st.reused_tokens);

    // 3. Cancel from another thread.
    g.max_tokens = 400;
    std::atomic<int> seen{0};
    std::thread killer([&] {
        while (seen.load() < 3) std::this_thread::sleep_for(std::chrono::milliseconds(1));
        e.cancel();
    });
    CHECK(e.chat(msgs, g, [&](const std::string &) { seen++; return true; }, st, err), "chat 3: %s", err.c_str());
    killer.join();
    printf("turn 3 (cancelled): %s\n", st.to_json().c_str());
    CHECK(st.stop_reason == "cancelled", "expected cancelled, got %s", st.stop_reason.c_str());
    CHECK(st.gen_tokens < 400, "cancel did not stop generation");

    // 4. Callback returning false stops too.
    g.max_tokens = 50;
    int calls = 0;
    CHECK(e.chat(msgs, g, [&](const std::string &) { return ++calls < 2; }, st, err), "chat 4: %s", err.c_str());
    CHECK(st.stop_reason == "cancelled" && calls == 2, "callback stop: %s %d", st.stop_reason.c_str(), calls);

    // 5. Context fitting: a long history is trimmed instead of failing.
    std::vector<rabbit::ChatMessage> longc = {{"system", "Be brief."}};
    for (int i = 0; i < 60; ++i) {
        longc.push_back({"user", "Tell me a long story about rabbits number " + std::to_string(i)});
        longc.push_back({"assistant", "Once upon a time there was a rabbit who lived in a field of clover and ran very fast."});
    }
    longc.push_back({"user", "What is 2+2?"});
    g.max_tokens = 8;
    CHECK(e.chat(longc, g, [&](const std::string &) { return true; }, st, err), "chat 5: %s", err.c_str());
    printf("turn 5 (long history): %s\n", st.to_json().c_str());
    CHECK(st.dropped_msgs > 0, "expected dropped messages");
    CHECK(st.prompt_tokens <= 512, "prompt exceeds context");

    // 6. A single huge message is trimmed to fit.
    std::string huge;
    for (int i = 0; i < 400; ++i) huge += "rabbit carrot clover meadow ";
    huge += "Question: what do rabbits eat?";
    CHECK(e.chat({{"user", huge}}, g, [&](const std::string &) { return true; }, st, err), "chat 6: %s", err.c_str());
    printf("turn 6 (huge message): %s\n", st.to_json().c_str());

    e.unload();
    CHECK(!e.loaded(), "unload");
    printf("ALL ENGINE TESTS PASSED\n");
    return 0;
}
