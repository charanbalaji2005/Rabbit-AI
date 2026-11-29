import { zValidator } from "@hono/zod-validator";
import { and, eq } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { providerKeys } from "../db/schema";
import type { AppEnv } from "../env";
import { encryptSecret, keyHint } from "../lib/crypto";
import { HttpError, ProviderError, providerErrorMessage } from "../lib/errors";
import { UnsafeUrlError, validateProviderUrl } from "../lib/ssrf";
import { BYOK_PROVIDERS, FREE_PROVIDERS, getAdapter, MODEL_CATALOG } from "../providers";
import { anyServerKey } from "../services/key-pool";
import { resolveCredentials, vaultAad } from "../services/credentials";
import { dailyLimit, freeModels, freeRemaining } from "../services/free-tier";

export const keys = new Hono<AppEnv>();

const PROVIDER_LABELS: Record<string, string> = {
  openai: "OpenAI", anthropic: "Anthropic", gemini: "Google Gemini", deepseek: "DeepSeek",
  openrouter: "OpenRouter", groq: "Groq", together: "Together AI", "free-gemini": "Rabbit Free (Gemini)", "free-openai": "Rabbit (OpenAI)", custom: "Custom endpoint", nexora: "Rabbit Open Models", free: "Rabbit Free (Groq)",
};

function byokProvider(p: string) {
  if (!(BYOK_PROVIDERS as readonly string[]).includes(p)) throw new HttpError(404, "Unknown provider");
  return p;
}

/** Key metadata only. Ciphertext and plaintext never leave the server. */
keys.get("/provider-keys", async (c) => {
  const rows = await c.get("db").select({
    provider: providerKeys.provider, keyHint: providerKeys.keyHint, baseUrl: providerKeys.baseUrl,
    enabled: providerKeys.enabled, updatedAt: providerKeys.updatedAt,
  }).from(providerKeys).where(eq(providerKeys.userId, c.get("user").id));
  return c.json({ keys: rows.filter((r) => r.provider !== "github") });
});

keys.put("/provider-keys/:provider", zValidator("json", z.object({
  apiKey: z.string().trim().min(8).max(500),
  baseUrl: z.string().trim().max(500).optional(),
})), async (c) => {
  const provider = byokProvider(c.req.param("provider"));
  const user = c.get("user");
  const { apiKey, baseUrl } = c.req.valid("json");
  let safeBase: string | null = null;
  if (provider === "custom") {
    if (!baseUrl) throw new HttpError(400, "A custom endpoint needs its base URL, e.g. https://api.example.com/v1");
    try {
      safeBase = validateProviderUrl(baseUrl);
    } catch (e) {
      throw new HttpError(400, e instanceof UnsafeUrlError ? e.message : "Invalid endpoint");
    }
  }
  const { ciphertext, iv } = await encryptSecret(apiKey, c.env.KEY_ENCRYPTION_SECRET, vaultAad(user.id, provider));
  await c.get("db").insert(providerKeys)
    .values({ userId: user.id, provider, ciphertext, iv, keyHint: keyHint(apiKey), baseUrl: safeBase })
    .onConflictDoUpdate({
      target: [providerKeys.userId, providerKeys.provider],
      set: { ciphertext, iv, keyHint: keyHint(apiKey), baseUrl: safeBase, enabled: true, updatedAt: new Date() },
    });
  return c.json({ saved: true, keyHint: keyHint(apiKey) });
});

keys.patch("/provider-keys/:provider", zValidator("json", z.object({ enabled: z.boolean() })), async (c) => {
  const provider = byokProvider(c.req.param("provider"));
  await c.get("db").update(providerKeys).set({ enabled: c.req.valid("json").enabled, updatedAt: new Date() })
    .where(and(eq(providerKeys.userId, c.get("user").id), eq(providerKeys.provider, provider)));
  return c.json({ saved: true });
});

keys.delete("/provider-keys/:provider", async (c) => {
  const provider = byokProvider(c.req.param("provider"));
  await c.get("db").delete(providerKeys).where(and(eq(providerKeys.userId, c.get("user").id), eq(providerKeys.provider, provider)));
  return c.json({ deleted: true });
});

keys.post("/provider-keys/:provider/test", async (c) => {
  const provider = c.req.param("provider");
  const adapter = getAdapter(provider, c.env);
  const creds = await resolveCredentials(c.get("db"), c.env, c.get("user").id, provider);
  try {
    await adapter.test(creds);
    return c.json({ ok: true, message: `${adapter.label} accepted your key.` });
  } catch (err) {
    const msg = err instanceof ProviderError ? providerErrorMessage(err.status, adapter.label) : `Couldn't reach ${adapter.label}.`;
    return c.json({ ok: false, message: msg });
  }
});

keys.get("/providers/:provider/models", async (c) => {
  const provider = c.req.param("provider");
  const adapter = getAdapter(provider, c.env);
  const creds = await resolveCredentials(c.get("db"), c.env, c.get("user").id, provider);
  try {
    return c.json({ models: (await adapter.listModels(creds)).slice(0, 500) });
  } catch (err) {
    throw new HttpError(502, err instanceof ProviderError ? providerErrorMessage(err.status, adapter.label) : `Couldn't list ${adapter.label} models.`);
  }
});

/** Catalog annotated with whether the user can actually use each provider right now. */
keys.get("/models", async (c) => {
  const db = c.get("db");
  const userId = c.get("user").id;
  const rows = await db.select({ provider: providerKeys.provider, enabled: providerKeys.enabled })
    .from(providerKeys).where(eq(providerKeys.userId, userId));
  const configured = new Set(rows.filter((r) => r.enabled).map((r) => r.provider));
  if (c.env.AI) configured.add("nexora");
  const [free, remaining] = await Promise.all([freeModels(c.env), (await anyServerKey(c.env)) ? freeRemaining(db, c.env, userId) : Promise.resolve(0)])
  for (const fp of FREE_PROVIDERS) if (remaining > 0 && free.some((m) => m.provider === fp)) configured.add(fp);
  const providers = ["free-openai", "free-gemini", "free", ...BYOK_PROVIDERS, "nexora"].filter((id) => !id.startsWith("free") || free.some((m) => m.provider === id)).map((id) => ({
    id, label: PROVIDER_LABELS[id], configured: configured.has(id), requiresKey: id !== "nexora" && !id.startsWith("free"),
  }));
  return c.json({
    providers,
    models: [...free, ...MODEL_CATALOG].map((m) => ({ ...m, available: configured.has(m.provider) })),
    free: { enabled: free.length > 0, remaining, dailyLimit: await dailyLimit(db, c.env) },
  });
});
