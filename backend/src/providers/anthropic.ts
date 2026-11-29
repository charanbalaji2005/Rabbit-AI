import { readSse } from "../lib/sse";
import { providerFetch, withTimeout } from "./http";
import type { ChatRequest, Credentials, ProviderAdapter } from "./types";

const BASE = "https://api.anthropic.com/v1";

export class AnthropicAdapter implements ProviderAdapter {
  readonly id = "anthropic";
  readonly label = "Anthropic";

  private headers(creds: Credentials): HeadersInit {
    return { "Content-Type": "application/json", "x-api-key": creds.apiKey, "anthropic-version": "2023-06-01" };
  }

  async *stream(req: ChatRequest, creds: Credentials): AsyncGenerator<string> {
    const system = req.messages.filter((m) => m.role === "system").map((m) => m.content).join("\n\n");
    const messages = req.messages.filter((m) => m.role !== "system").map((m) => ({
      role: m.role,
      content: m.images?.length
        ? [...m.images.map((i) => ({ type: "image", source: { type: "base64", media_type: i.mime, data: i.data } })), { type: "text", text: m.content }]
        : m.content,
    }));
    const res = await providerFetch(`${BASE}/messages`, {
      method: "POST",
      headers: this.headers(creds),
      body: JSON.stringify({
        model: req.model,
        max_tokens: req.maxTokens ?? 4096,
        temperature: req.temperature,
        system: system || undefined,
        messages,
        stream: true,
      }),
      signal: withTimeout(req.signal),
    }, this.label);
    if (!res.body) return;
    for await (const ev of readSse(res.body)) {
      try {
        const j = JSON.parse(ev.data) as { type?: string; delta?: { type?: string; text?: string } };
        if (j.type === "content_block_delta" && j.delta?.type === "text_delta" && j.delta.text) yield j.delta.text;
        if (j.type === "message_stop") return;
      } catch { /* ignore */ }
    }
  }

  async test(creds: Credentials) {
    await this.listModels(creds);
  }

  async listModels(creds: Credentials): Promise<string[]> {
    const res = await providerFetch(`${BASE}/models?limit=100`, { headers: this.headers(creds), signal: withTimeout(undefined, 15_000) }, this.label);
    const j = (await res.json()) as { data?: { id: string }[] };
    return (j.data ?? []).map((m) => m.id);
  }
}
