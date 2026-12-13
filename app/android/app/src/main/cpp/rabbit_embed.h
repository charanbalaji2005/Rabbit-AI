// Sentence embeddings (all-MiniLM-L6-v2 GGUF) with llama.cpp, for on-device semantic memory.
// No JNI/Android dependencies, so it also builds on a desktop for tests.
#pragma once

#include <string>
#include <vector>

struct llama_model;
struct llama_context;

namespace rabbit {

class Embedder {
public:
    Embedder() = default;
    ~Embedder();
    Embedder(const Embedder &) = delete;
    Embedder & operator=(const Embedder &) = delete;

    bool load(const std::string & path, int n_threads, std::string & err);
    int dim() const { return dim_; }

    // One L2-normalised vector per text (so cosine similarity is a dot product), concatenated.
    // Texts longer than the model's window are cut to fit.
    bool embed(const std::vector<std::string> & texts, std::vector<float> & out, std::string & err);

private:
    llama_model *   model_ = nullptr;
    llama_context * ctx_   = nullptr;
    int dim_ = 0;
    int n_ctx_ = 0;
};

}  // namespace rabbit
