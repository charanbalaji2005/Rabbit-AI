import { readSse } from "../lib/sse";
import { providerFetch, withTimeout } from "./http";
import type { ChatRequest, Credentials, ProviderAdapter } from "./types";

const BASE = "https://generativelanguage.googleapis.com/v1beta";

export class GeminiAdapter implements ProviderAdapter {
  constructor(readonly id = "gemini", readonly label = "Google Gemini") {}

  async *stream(req: ChatRequest, creds: Credentials): AsyncGenerator<string> {
    const system = req.messages.filter((m) => m.role === "system").map((m) => m.content).join("\n\n");
    const contents = req.messages
      .filter((m) => m.role !== "system")
      .map((m) => ({
        role: m.role === "assistant" ? "model" : "user",
        parts: [{ text: m.content }, ...(m.images ?? []).map((i) => ({ inlineData: { mimeType: i.mime, data: i.data } }))],
      }));
    const model = encodeURIComponent(req.model.replace(/^models\//, ""));
    const res = await providerFetch(`${BASE}/models/${model}:streamGenerateContent?alt=sse`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-goog-api-key": creds.apiKey },
      body: JSON.stringify({
        systemInstruction: system ? { parts: [{ text: system }] } : undefined,
        contents,
        generationConfig: { temperature: req.temperature, maxOutputTokens: req.maxTokens },
      }),
      signal: withTimeout(req.signal),
    }, this.label);
    if (!res.body) return;
    for await (const ev of readSse(res.body)) {
      try {
        const j = JSON.parse(ev.data) as { candidates?: { content?: { parts?: { text?: string }[] } }[] };
        for (const p of j.candidates?.[0]?.content?.parts ?? []) if (p.text) yield p.text;
      } catch { /* ignore */ }
    }
  }

  async test(creds: Credentials) {
    await this.listModels(creds);
  }

  async listModels(creds: Credentials): Promise<string[]> {
    const res = await providerFetch(`${BASE}/models?pageSize=200`, {
      headers: { "x-goog-api-key": creds.apiKey }, signal: withTimeout(undefined, 15_000),
    }, this.label);
    const j = (await res.json()) as { models?: { name: string; supportedGenerationMethods?: string[] }[] };
    return (j.models ?? [])
      .filter((m) => m.supportedGenerationMethods?.includes("generateContent"))
      .map((m) => m.name.replace(/^models\//, ""));
  }
}
