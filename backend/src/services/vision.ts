/**
 * Image understanding for every model.
 *
 * Vision models (Gemini, Claude, GPT-4o/4.1, Llama 4…) get the image itself. Text-only models
 * (the default Groq gpt-oss, DeepSeek, most open models) used to receive an image they silently
 * ignored. Now a server vision model first turns each image into a detailed description, including
 * a verbatim transcription of every visible piece of text, which the chat model reads like a file.
 */
import { collect, type ImagePart } from "../providers/types";
import type { Env } from "../env";
import { getAdapter } from "../providers";
import { hasServerKey } from "./key-pool";

/** Whether a provider/model can read images directly. */
export function supportsVision(provider: string, model: string): boolean {
  const m = model.toLowerCase();
  switch (provider) {
    case "gemini":
    case "free-gemini":
    case "anthropic":
      return true;
    case "openai":
    case "free-openai":
      return /gpt-4o|gpt-4\.1|gpt-5|o\d|vision/.test(m) && !/gpt-3\.5/.test(m);
    case "groq":
    case "free":
      return /llama-4|scout|maverick|vision|vl\b|-vl-/.test(m);
    case "openrouter":
      return /gemini|claude|gpt-4o|gpt-4\.1|gpt-5|llama-4|vision|-vl|pixtral|qwen.*vl/.test(m);
    default:
      return false;
  }
}

const PROMPT = `You are the eyes of a text-only assistant. Describe this image so that someone who cannot see it can answer any question about it.

1. TEXT: Transcribe ALL visible text exactly, top to bottom, keeping line breaks, numbers, names, emails, code and table cells. Write "(no text)" if there is none.
2. WHAT IT IS: the kind of image (photo, screenshot of an app/website/email, document, chart, diagram, handwriting, meme…).
3. DETAILS: layout, people, objects, colours, UI elements and their state, chart axes/series/values, anything notable.

Be factual and complete. Do not guess beyond what is visible.`;

/** Server vision models to try, best first: free Gemini, then OpenAI if the server has a key. */
async function describers(env: Env): Promise<{ provider: string; model: string }[]> {
  const list: { provider: string; model: string }[] = [];
  if (await hasServerKey(env, "gemini")) {
    // Several Gemini models: a popular one is sometimes overloaded ("high demand"), others usually aren't.
    const models = [env.GEMINI_MODEL?.trim(), "gemini-2.5-flash", "gemini-2.0-flash"].filter((m): m is string => Boolean(m));
    for (const model of [...new Set(models)]) list.push({ provider: "free-gemini", model });
  }
  if (await hasServerKey(env, "openai")) list.push({ provider: "free-openai", model: "gpt-4.1-mini" });
  return list;
}

export async function canDescribeImages(env: Env): Promise<boolean> {
  return (await describers(env)).length > 0;
}

/**
 * Describes one image with the first server vision model that works. The user's question steers
 * the focus; the transcription is always complete. Returns null if no vision model is available.
 */
export async function describeImage(env: Env, image: ImagePart, question: string, signal?: AbortSignal): Promise<string | null> {
  for (const d of await describers(env)) {
    try {
      const text = await collect(getAdapter(d.provider, env).stream({
        model: d.model, temperature: 0, maxTokens: 1500, signal,
        messages: [{ role: "user", content: `${PROMPT}${question.trim() ? `\n\nThe user's question about it: "${question.trim().slice(0, 500)}"` : ""}`, images: [image] }],
      }, { apiKey: "server-pool" }));
      if (text.trim()) return text.trim();
    } catch (e) {
      console.warn(`vision: ${d.provider}/${d.model} failed: ${e instanceof Error ? e.message.slice(0, 160) : e}`);
    }
  }
  return null;
}
