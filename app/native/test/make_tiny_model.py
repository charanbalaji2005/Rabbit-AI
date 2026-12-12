#!/usr/bin/env python3
"""Writes a tiny random-weight Qwen2-architecture GGUF with the real Qwen2 tokenizer.

The answers are gibberish, but the file exercises exactly the same code paths as a real
model (GGUF loading, ChatML template, tokenizer, KV cache, sampling, quantization), so the
engine can be tested in CI without downloading gigabytes.

    python3 make_tiny_model.py --llama-cpp app/native/llama.cpp --out tiny-qwen2-f16.gguf
"""
import argparse
import sys
from pathlib import Path

import numpy as np

CHATML = (
    "{% for message in messages %}{{'<|im_start|>' + message['role'] + '\\n' + message['content'] + '<|im_end|>' + '\\n'}}"
    "{% endfor %}{% if add_generation_prompt %}{{ '<|im_start|>assistant\\n' }}{% endif %}"
)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--llama-cpp", required=True, help="llama.cpp source dir (for gguf-py and the Qwen2 vocab)")
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    root = Path(args.llama_cpp).resolve()
    sys.path.insert(0, str(root / "gguf-py"))
    import gguf  # noqa: E402

    vocab = gguf.GGUFReader(str(root / "models" / "ggml-vocab-qwen2.gguf"))
    rng = np.random.default_rng(0)
    n_embd, n_ff, n_layer, n_head, n_head_kv, n_ctx = 256, 512, 2, 4, 2, 1024
    n_embd_kv = n_embd // n_head * n_head_kv

    w = gguf.GGUFWriter(args.out, "qwen2")
    w.add_name("rabbit-tiny-test")
    w.add_context_length(n_ctx)
    w.add_embedding_length(n_embd)
    w.add_block_count(n_layer)
    w.add_feed_forward_length(n_ff)
    w.add_head_count(n_head)
    w.add_head_count_kv(n_head_kv)
    w.add_rope_freq_base(1_000_000.0)
    w.add_layer_norm_rms_eps(1e-6)
    w.add_file_type(gguf.LlamaFileType.MOSTLY_F16)

    n_vocab = 0
    for field in vocab.fields.values():
        if not field.name.startswith("tokenizer."):
            continue
        if field.name == "tokenizer.chat_template":
            continue
        t = field.types[0]
        if t == gguf.GGUFValueType.ARRAY:
            sub = field.types[1]
            if sub == gguf.GGUFValueType.STRING:
                vals = [bytes(field.parts[i]).decode("utf-8") for i in field.data]
            else:
                vals = [field.parts[i].tolist()[0] for i in field.data]
            if field.name == "tokenizer.ggml.tokens":
                n_vocab = len(vals)
            w.add_array(field.name, vals)
        elif t == gguf.GGUFValueType.STRING:
            w.add_string(field.name, bytes(field.parts[field.data[0]]).decode("utf-8"))
        else:
            val = field.parts[field.data[0]].tolist()[0]
            if t == gguf.GGUFValueType.BOOL:
                w.add_bool(field.name, bool(val))
            elif t in (gguf.GGUFValueType.UINT32,):
                w.add_uint32(field.name, int(val))
            elif t in (gguf.GGUFValueType.INT32,):
                w.add_int32(field.name, int(val))
            else:
                w.add_uint32(field.name, int(val))
    # ChatML end-of-turn so generation stops like the real Qwen models.
    w.add_chat_template(CHATML)
    assert n_vocab > 0, "no tokens in vocab file"

    def mat(rows: int, cols: int) -> np.ndarray:
        return (rng.standard_normal((rows, cols)) * 0.02).astype(np.float16)

    def vec(n: int, value: float | None = None) -> np.ndarray:
        return (np.full(n, value, dtype=np.float32) if value is not None else (rng.standard_normal(n) * 0.02).astype(np.float32))

    w.add_tensor("token_embd.weight", mat(n_vocab, n_embd))
    w.add_tensor("output_norm.weight", vec(n_embd, 1.0))
    w.add_tensor("output.weight", mat(n_vocab, n_embd))
    for i in range(n_layer):
        p = f"blk.{i}."
        w.add_tensor(p + "attn_norm.weight", vec(n_embd, 1.0))
        w.add_tensor(p + "attn_q.weight", mat(n_embd, n_embd))
        w.add_tensor(p + "attn_q.bias", vec(n_embd))
        w.add_tensor(p + "attn_k.weight", mat(n_embd_kv, n_embd))
        w.add_tensor(p + "attn_k.bias", vec(n_embd_kv))
        w.add_tensor(p + "attn_v.weight", mat(n_embd_kv, n_embd))
        w.add_tensor(p + "attn_v.bias", vec(n_embd_kv))
        w.add_tensor(p + "attn_output.weight", mat(n_embd, n_embd))
        w.add_tensor(p + "ffn_norm.weight", vec(n_embd, 1.0))
        w.add_tensor(p + "ffn_gate.weight", mat(n_ff, n_embd))
        w.add_tensor(p + "ffn_up.weight", mat(n_ff, n_embd))
        w.add_tensor(p + "ffn_down.weight", mat(n_embd, n_ff))

    w.write_header_to_file()
    w.write_kv_data_to_file()
    w.write_tensors_to_file()
    w.close()
    print(f"wrote {args.out}: vocab {n_vocab}, {Path(args.out).stat().st_size / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
