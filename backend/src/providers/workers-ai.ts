import { ProviderError } from "../lib/errors";
import { readSse } from "../lib/sse";
import type { ChatRequest, ProviderAdapter } from "./types";

/** Cloudflare Workers AI: open models served by Cloudflare, no user key needed. */
export class WorkersAIAdapter implements ProviderAdapter {
  readonly id = "nexora";
  readonly label = "Rabbit Open Models";

  constructor(private ai: Ai | undefined) {}

  async *stream(req: ChatRequest): AsyncGenerator<string> {
    if (!this.ai) throw new ProviderError(503, "Rabbit Open Models aren't enabled on this server.");
    const out = (await this.ai.run(req.model as Parameters<Ai["run"]>[0], {
      messages: req.messages,
      stream: true,
      max_tokens: req.maxTokens ?? 2048,
      temperature: req.temperature,
    } as never)) as unknown;
    if (!(out instanceof ReadableStream)) return;
    for await (const ev of readSse(out as ReadableStream<Uint8Array>)) {
      if (ev.data === "[DONE]") return;
      try {
        const j = JSON.parse(ev.data) as { response?: string };
        if (j.response) yield j.response;
      } catch { /* ignore */ }
    }
  }

  async test() {
    if (!this.ai) throw new ProviderError(503, "Rabbit Open Models aren't enabled on this server.");
  }

  async listModels(): Promise<string[]> {
    return OPEN_MODELS.map((m) => m.id);
  }
}

export const OPEN_MODELS = [
  { id: "@cf/meta/llama-3.1-8b-instruct", name: "Llama 3.1 8B" },
  { id: "@cf/qwen/qwen1.5-14b-chat-awq", name: "Qwen 1.5 14B" },
  { id: "@cf/google/gemma-7b-it-lora", name: "Gemma 7B" },
];
