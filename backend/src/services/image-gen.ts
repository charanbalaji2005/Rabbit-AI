import type { Env } from "../env";

/**
 * Text-to-image with a fallback chain (Groq has no image models):
 *   1. Gemini image model (GEMINI_API_KEY; needs image quota on the Google account),
 *   2. Pollinations (free; POLLINATIONS_API_KEY recommended, anonymous access is rate-limited),
 *   3. OpenAI gpt-image-1, only when IMAGE_OPENAI=true (billed to the OpenAI account).
 * Returns PNG/JPEG bytes and which provider made them.
 */
export interface GeneratedImage {
  bytes: Uint8Array;
  mime: string;
  provider: string;
}

export class ImageGenError extends Error {}

const b64ToBytes = (b64: string) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

async function gemini(env: Env, prompt: string): Promise<GeneratedImage> {
  const models = (env.GEMINI_IMAGE_MODEL?.trim() || "gemini-2.5-flash-image,gemini-3.1-flash-lite-image").split(",").map((s) => s.trim()).filter(Boolean);
  let last = "";
  for (const model of models) {
    const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
      method: "POST",
      headers: { "x-goog-api-key": env.GEMINI_API_KEY!, "Content-Type": "application/json" },
      body: JSON.stringify({ contents: [{ parts: [{ text: prompt }] }], generationConfig: { responseModalities: ["IMAGE", "TEXT"] } }),
      signal: AbortSignal.timeout(90_000),
    });
    const j = (await res.json().catch(() => null)) as { error?: { message?: string }; candidates?: { content?: { parts?: { inlineData?: { mimeType: string; data: string } }[] } }[] } | null;
    const part = j?.candidates?.[0]?.content?.parts?.find((p) => p.inlineData);
    if (res.ok && part?.inlineData) return { bytes: b64ToBytes(part.inlineData.data), mime: part.inlineData.mimeType || "image/png", provider: `gemini:${model}` };
    last = `${model}: ${res.status} ${j?.error?.message?.slice(0, 120) ?? "no image returned"}`;
  }
  throw new ImageGenError(`Gemini: ${last}`);
}

async function pollinations(env: Env, prompt: string): Promise<GeneratedImage> {
  const key = env.POLLINATIONS_API_KEY?.trim();
  let last = "";
  for (let attempt = 0; attempt < 3; attempt++) {
    const seed = Math.floor(Math.random() * 1_000_000_000);
    const url = `https://image.pollinations.ai/prompt/${encodeURIComponent(prompt)}?width=1024&height=1024&nologo=true&seed=${seed}${key ? "&model=flux" : ""}`;
    const res = await fetch(url, { headers: key ? { Authorization: `Bearer ${key}` } : {}, signal: AbortSignal.timeout(90_000) });
    const type = res.headers.get("content-type") ?? "";
    if (res.ok && type.startsWith("image/")) return { bytes: new Uint8Array(await res.arrayBuffer()), mime: type.split(";")[0]!, provider: "pollinations" };
    last = `${res.status} ${(await res.text().catch(() => "")).slice(0, 120)}`;
    // 503 "at its limit, retry after 10s"; 429/402 "free limit: 1 image every 45 s per IP".
    if (res.status !== 503 && res.status !== 429 && res.status !== 402) break;
    if (attempt < 2) await sleep(res.status === 503 ? 10_000 : 16_000);
  }
  throw new ImageGenError(`Pollinations: ${last}`);
}

async function openai(env: Env, prompt: string): Promise<GeneratedImage> {
  const res = await fetch("https://api.openai.com/v1/images/generations", {
    method: "POST",
    headers: { Authorization: `Bearer ${env.OPENAI_API_KEY}`, "Content-Type": "application/json" },
    body: JSON.stringify({ model: env.OPENAI_IMAGE_MODEL?.trim() || "gpt-image-1", prompt, size: "1024x1024", n: 1 }),
    signal: AbortSignal.timeout(120_000),
  });
  const j = (await res.json().catch(() => null)) as { data?: { b64_json?: string }[]; error?: { message?: string } } | null;
  const b64 = j?.data?.[0]?.b64_json;
  if (res.ok && b64) return { bytes: b64ToBytes(b64), mime: "image/png", provider: "openai" };
  throw new ImageGenError(`OpenAI: ${res.status} ${j?.error?.message?.slice(0, 120) ?? ""}`);
}

export async function generateImage(env: Env, prompt: string): Promise<GeneratedImage> {
  const steps: (() => Promise<GeneratedImage>)[] = [];
  if (env.GEMINI_API_KEY) steps.push(() => gemini(env, prompt));
  steps.push(() => pollinations(env, prompt));
  if (env.OPENAI_API_KEY && env.IMAGE_OPENAI === "true") steps.push(() => openai(env, prompt));
  const errors: string[] = [];
  for (const step of steps) {
    try {
      return await step();
    } catch (e) {
      errors.push(e instanceof Error ? e.message : String(e));
    }
  }
  console.error("image generation failed", errors.join(" | "));
  throw new ImageGenError(errors.join(" | "));
}
