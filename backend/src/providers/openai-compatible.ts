import { readSse } from "../lib/sse";
import { providerFetch, withTimeout } from "./http";
import type { ChatRequest, Credentials, ProviderAdapter } from "./types";

/** OpenAI Chat Completions format: OpenAI, DeepSeek, OpenRouter, Groq and custom endpoints. */
export class OpenAICompatibleAdapter implements ProviderAdapter {
  constructor(readonly id: string, readonly label: string, private defaultBaseUrl?: string) {}

  private base(creds: Credentials): string {
    const b = creds.baseUrl ?? this.defaultBaseUrl;
    if (!b) throw new Error(`${this.label} needs an endpoint URL`);
    return b.replace(/\/+$/, "");
  }

  private headers(creds: Credentials): HeadersInit {
    const h: Record<string, string> = { "Content-Type": "application/json", Authorization: `Bearer ${creds.apiKey}` };
    if (this.id === "openrouter") {
      h["HTTP-Referer"] = "https://rabbit-ai-api.onrender.com";
      h["X-Title"] = "Rabbit AI";
    }
    return h;
  }

  async *stream(req: ChatRequest, creds: Credentials): AsyncGenerator<string> {
    const res = await providerFetch(`${this.base(creds)}/chat/completions`, {
      method: "POST",
      headers: this.headers(creds),
      body: JSON.stringify({
        model: req.model,
        messages: req.messages.map((m) => m.images?.length
          ? { role: m.role, content: [{ type: "text", text: m.content }, ...m.images.map((i) => ({ type: "image_url", image_url: { url: `data:${i.mime};base64,${i.data}` } }))] }
          : { role: m.role, content: m.content }),
        temperature: req.temperature,
        max_tokens: req.maxTokens,
        stream: true,
      }),
      signal: withTimeout(req.signal),
    }, this.label);
    if (!res.body) return;
    for await (const ev of readSse(res.body)) {
      if (ev.data === "[DONE]") return;
      try {
        const j = JSON.parse(ev.data) as { choices?: { delta?: { content?: string | null } }[] };
        const text = j.choices?.[0]?.delta?.content;
        if (text) yield text;
      } catch { /* ignore keep-alive / malformed lines */ }
    }
  }

  async test(creds: Credentials) {
    await this.listModels(creds);
  }

  async listModels(creds: Credentials): Promise<string[]> {
    const res = await providerFetch(`${this.base(creds)}/models`, { headers: this.headers(creds), signal: withTimeout(undefined, 15_000) }, this.label);
    const j = (await res.json()) as { data?: { id: string }[] };
    return (j.data ?? []).map((m) => m.id).sort();
  }
}
