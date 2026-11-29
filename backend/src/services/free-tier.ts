import { and, eq, sql } from "drizzle-orm";
import type { DB } from "../db/client";
import { freeUsage } from "../db/schema";
import type { Env } from "../env";
import { HttpError } from "../lib/errors";
import { freeDailyLimit } from "./settings";
import { anyServerKey, hasServerKey, serverKey } from "./key-pool";
import type { CatalogModel } from "../providers";

export const GROQ_BASE = "https://api.groq.com/openai/v1";
/** Effective daily allowance (admin override or FREE_DAILY_MESSAGES). */
export const dailyLimit = (db: DB, env: Env) => freeDailyLimit(db, env);
const today = () => new Date().toISOString().slice(0, 10);

export async function freeRemaining(db: DB, env: Env, userId: string): Promise<number> {
  const [row] = await db.select({ count: freeUsage.count }).from(freeUsage)
    .where(and(eq(freeUsage.userId, userId), eq(freeUsage.day, today()))).limit(1);
  return Math.max(0, (await dailyLimit(db, env)) - (row?.count ?? 0));
}

/** Atomically counts one free message; throws when today's allowance is used up. */
export async function consumeFree(db: DB, env: Env, userId: string) {
  if (!(await anyServerKey(env))) throw new HttpError(503, "The free tier isn't enabled on this server. Add your own key in Provider keys.");
  const limit = await dailyLimit(db, env);
  const rows = await db.execute<{ count: number }>(sql`
    insert into free_usage (user_id, day, count) values (${userId}, ${today()}, 1)
    on conflict (user_id, day) do update set count = free_usage.count + 1
    where free_usage.count < ${limit}
    returning count`);
  if (!rows.rows.length) {
    throw new HttpError(429, `You've used today's ${limit} free messages. They reset at midnight UTC, or add your own Groq key (also free) in Provider keys for higher limits.`);
  }
}

const SKIP = /whisper|tts|playai|guard|embed|distil|orpheus|allam|saba/i;
// Used only if Groq's model list can't be fetched (Groq retired the Llama 3.x models in 2026).
const FALLBACK = ["openai/gpt-oss-120b", "openai/gpt-oss-20b", "qwen/qwen3.8-27b"];

let cache: { at: number; models: CatalogModel[] } | null = null;
let geminiCache: { at: number; models: CatalogModel[] } | null = null;

/** Gemini models available on the server's key (free tier), fetched live and cached for an hour. */
export async function freeGeminiModels(env: Env): Promise<CatalogModel[]> {
  const geminiKey = await serverKey(env, "gemini");
  if (!geminiKey) return [];
  if (geminiCache && Date.now() - geminiCache.at < 3_600_000) return geminiCache.models;
  let models: CatalogModel[];
  const preferred = env.GEMINI_MODEL?.trim() || "gemini-2.5-flash";
  try {
    const res = await fetch("https://generativelanguage.googleapis.com/v1beta/models?pageSize=200", { headers: { "x-goog-api-key": geminiKey }, signal: AbortSignal.timeout(8000) });
    if (!res.ok) throw new Error(String(res.status));
    const j = (await res.json()) as { models: { name: string; displayName?: string; inputTokenLimit?: number; supportedGenerationMethods?: string[] }[] };
    models = j.models
      .filter((m) => m.supportedGenerationMethods?.includes("generateContent") && /gemini-[\d.]+-(flash|pro)/.test(m.name) && !/tts|image|live|audio|embedding|thinking-exp|preview-\d{2}-\d{2}$/.test(m.name))
      .map((m) => ({
        id: m.name.replace(/^models\//, ""), name: m.displayName ?? m.name, provider: "free-gemini",
        description: `Google · ${Math.round((m.inputTokenLimit ?? 32768) / 1000)}k context · free · reads images`,
        context: m.inputTokenLimit, capabilities: ["chat", "vision", ...(/pro/.test(m.name) ? ["reasoning", "code"] : [])],
      }))
      // The configured model always comes first, so it's the default and never cut by the limit below.
      .sort((a, b) => Number(b.id === preferred) - Number(a.id === preferred))
      .slice(0, 8);
  } catch {
    models = [{ id: preferred, name: preferred, provider: "free-gemini", description: "Google · free · reads images", capabilities: ["chat", "vision"] }];
  }
  geminiCache = { at: Date.now(), models };
  return models;
}

function pretty(id: string): string {
  const base = id.split("/").pop()!;
  return base.split("-").map((p) => (/^\d/.test(p) || p.length <= 3 ? p.toUpperCase() : p[0]!.toUpperCase() + p.slice(1))).join(" ")
    .replace(/(\d+)B\b/g, "$1B");
}

/** All chat models Groq currently serves, fetched live with the server key and cached for an hour. */
export async function freeModels(env: Env): Promise<CatalogModel[]> {
  const [groq, gemini, openai] = await Promise.all([freeGroqModels(env), freeGeminiModels(env), freeOpenAIModels(env)]);
  // Groq first: it is the app's default AI (the app picks the first available free model).
  return [...groq, ...openai, ...gemini];
}

async function freeGroqModels(env: Env): Promise<CatalogModel[]> {
  const groqKey = await serverKey(env, "groq");
  if (!groqKey) return [];
  if (cache && Date.now() - cache.at < 3_600_000) return cache.models;
  // Default model for new chats; override with GROQ_DEFAULT_MODEL.
  const preferred = env.GROQ_DEFAULT_MODEL?.trim() || "openai/gpt-oss-120b";
  let models: CatalogModel[];
  try {
    const res = await fetch(`${GROQ_BASE}/models`, { headers: { Authorization: `Bearer ${groqKey}` }, signal: AbortSignal.timeout(8000) });
    if (!res.ok) throw new Error(String(res.status));
    const j = (await res.json()) as { data: { id: string; owned_by?: string; active?: boolean; context_window?: number }[] };
    models = j.data
      .filter((m) => m.active !== false && !SKIP.test(m.id))
      .sort((a, b) => Number(b.id === preferred) - Number(a.id === preferred) || (b.context_window ?? 0) - (a.context_window ?? 0) || a.id.localeCompare(b.id))
      .map((m) => ({
        id: m.id, name: pretty(m.id), provider: "free",
        description: `${m.owned_by ?? "Groq"} · ${Math.round((m.context_window ?? 8192) / 1000)}k context · free`,
        context: m.context_window,
        capabilities: ["chat", ...(/llama-4|scout|maverick|vision/.test(m.id) ? ["vision"] : []), ...(/gpt-oss|qwen3|deepseek|kimi|compound/.test(m.id) ? ["reasoning"] : []), ...(/70b|120b|qwen|kimi|maverick|coder/.test(m.id) ? ["code"] : [])],
      }));
  } catch {
    models = [preferred, ...FALLBACK.filter((id) => id !== preferred)].map((id) => ({ id, name: pretty(id), provider: "free", description: "Groq · free", capabilities: ["chat"] }));
  }
  cache = { at: Date.now(), models };
  return models;
}

/** OpenAI models offered on the server's OpenAI key (OPENAI_FREE_MODELS), sharing the daily allowance. */
export async function freeOpenAIModels(env: Env): Promise<CatalogModel[]> {
  if (!(await hasServerKey(env, "openai"))) return [];
  const ids = (env.OPENAI_FREE_MODELS?.trim() || "gpt-4.1-mini,gpt-4o-mini").split(",").map((s) => s.trim()).filter(Boolean);
  return ids.map((id) => ({
    id, name: pretty(id).replace(/^Gpt/, "GPT"), provider: "free-openai",
    description: "OpenAI · included with Rabbit AI",
    capabilities: ["chat", "code", ...(/4o|4\.1|5/.test(id) ? ["vision"] : []), ...(/^o\d|gpt-5/.test(id) ? ["reasoning"] : [])],
  }));
}
