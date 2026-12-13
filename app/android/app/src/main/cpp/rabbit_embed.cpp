#include "rabbit_embed.h"

#include <algorithm>
#include <cmath>

#include "llama.h"

namespace rabbit {

Embedder::~Embedder() {
    if (ctx_) llama_free(ctx_);
    if (model_) llama_model_free(model_);
}

bool Embedder::load(const std::string & path, int n_threads, std::string & err) {
    llama_model_params mp = llama_model_default_params();
    mp.n_gpu_layers = 0;
    mp.load_mode    = LLAMA_LOAD_MODE_MMAP;
    model_ = llama_model_load_from_file(path.c_str(), mp);
    if (!model_) {
        err = "Couldn't load the embedding model.";
        return false;
    }
    const int n_train = llama_model_n_ctx_train(model_);
    n_ctx_ = n_train > 0 ? std::min(n_train, 512) : 512;

    llama_context_params cp = llama_context_default_params();
    cp.n_ctx           = static_cast<uint32_t>(n_ctx_);
    cp.n_batch         = static_cast<uint32_t>(n_ctx_);
    cp.n_ubatch        = static_cast<uint32_t>(n_ctx_);  // encoder models need the whole text in one ubatch
    cp.n_seq_max       = 1;
    cp.n_threads       = std::max(1, n_threads);
    cp.n_threads_batch = std::max(1, n_threads);
    cp.embeddings      = true;
    cp.pooling_type    = LLAMA_POOLING_TYPE_MEAN;  // sentence-transformers pooling for MiniLM
    cp.no_perf         = true;
    ctx_ = llama_init_from_model(model_, cp);
    if (!ctx_) {
        err = "Not enough memory for the embedding model.";
        return false;
    }
    dim_ = llama_model_n_embd(model_);
    return true;
}

bool Embedder::embed(const std::vector<std::string> & texts, std::vector<float> & out, std::string & err) {
    if (!ctx_) {
        err = "The embedding model isn't loaded.";
        return false;
    }
    out.clear();
    out.reserve(texts.size() * static_cast<size_t>(dim_));
    const llama_vocab * vocab = llama_model_get_vocab(model_);
    const bool encoder_only = llama_model_has_encoder(model_) && !llama_model_has_decoder(model_);
    llama_batch_ext * batch = llama_batch_ext_init(ctx_);
    if (!batch) {
        err = "Couldn't allocate a batch.";
        return false;
    }
    std::vector<llama_token> toks;
    bool ok = true;
    for (const auto & text : texts) {
        int n = -llama_tokenize(vocab, text.c_str(), static_cast<int32_t>(text.size()), nullptr, 0, true, true);
        if (n <= 0) n = 1;
        toks.resize(static_cast<size_t>(n));
        n = llama_tokenize(vocab, text.c_str(), static_cast<int32_t>(text.size()), toks.data(), n, true, true);
        if (n < 0) n = 0;
        toks.resize(static_cast<size_t>(n));
        if (static_cast<int>(toks.size()) > n_ctx_) {
            // Keep [CLS] … and the final [SEP] so the text stays well-formed.
            const llama_token last = toks.back();
            toks.resize(static_cast<size_t>(n_ctx_));
            toks.back() = last;
        }
        llama_memory_clear(llama_get_memory(ctx_), true);
        llama_batch_ext_clear(batch);
        for (size_t j = 0; j < toks.size(); ++j) {
            const int32_t idx = llama_batch_ext_add_token(batch, 0, toks[j]);
            const llama_pos pos = static_cast<llama_pos>(j);
            llama_batch_ext_set_pos(batch, idx, &pos);
            llama_batch_ext_set_output_embd(batch, idx, true);
        }
        const float * v = nullptr;
        if (!toks.empty() &&
            llama_process(ctx_, encoder_only ? LLAMA_PROCESS_TYPE_ENCODE : LLAMA_PROCESS_TYPE_DECODE, batch) == 0) {
            v = llama_get_embeddings_seq(ctx_, 0);
        }
        if (!v) {
            // Empty or failed text: a zero vector matches nothing.
            out.insert(out.end(), static_cast<size_t>(dim_), 0.0f);
            if (!toks.empty()) {
                err = "Embedding failed.";
                ok = false;
                break;
            }
            continue;
        }
        double norm = 0;
        for (int k = 0; k < dim_; ++k) norm += static_cast<double>(v[k]) * v[k];
        const float inv = norm > 0 ? static_cast<float>(1.0 / std::sqrt(norm)) : 0.0f;
        for (int k = 0; k < dim_; ++k) out.push_back(v[k] * inv);
    }
    llama_batch_ext_free(batch);
    return ok;
}

}  // namespace rabbit
