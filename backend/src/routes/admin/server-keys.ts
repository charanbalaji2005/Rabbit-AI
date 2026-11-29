import { zValidator } from "@hono/zod-validator";
import { asc, eq, sql } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { serverKeys } from "../../db/schema";
import { encryptSecret, decryptSecret, keyHint } from "../../lib/crypto";
import { ProviderError, providerErrorMessage } from "../../lib/errors";
import { GeminiAdapter } from "../../providers/gemini";
import { OpenAICompatibleAdapter } from "../../providers/openai-compatible";
import type { ProviderAdapter } from "../../providers/types";
import {
  POOL_LABEL, POOL_PROVIDERS, type PoolProvider, candidates, classifyFailure, envKey, envState, invalidatePool, poolAad, reportFailure, reportSuccess,
} from "../../services/key-pool";
import { getSettings, saveSettings } from "../../services/settings";
import { type AdminEnv, auditAs, requireElevated, requireOwner } from "./guard";
import { iso, isUuid } from "./util";

/** Server AI keys: the pool behind the free tier, with automatic failover. */
export const adminServerKeys = new Hono<AdminEnv>();

/** Raw adapters (not pooled) so a test exercises exactly one key. */
function rawAdapter(p: PoolProvider): ProviderAdapter {
  if (p === "groq") return new OpenAICompatibleAdapter("groq", "Groq", "https://api.groq.com/openai/v1");
  if (p === "gemini") return new GeminiAdapter("gemini", "Google Gemini");
  return new OpenAICompatibleAdapter("openai", "OpenAI", "https://api.openai.com/v1");
}

async function testKey(p: PoolProvider, apiKey: string): Promise<{ ok: true } | { ok: false; status: number; message: string }> {
  try {
    await rawAdapter(p).test({ apiKey });
    return { ok: true };
  } catch (e) {
    if (e instanceof ProviderError) return { ok: false, status: e.status, message: e.message };
    return { ok: false, status: 0, message: e instanceof Error ? e.message : "Test failed" };
  }
}

const row = (r: typeof serverKeys.$inferSelect, active: string | undefined) => ({
  id: r.id, label: r.label, keyHint: r.keyHint, priority: r.priority, enabled: r.enabled,
  // A cooldown that has passed is reported as active again.
  status: r.status === "cooldown" && r.cooldownUntil && r.cooldownUntil.getTime() <= Date.now() ? "active" : r.status,
  cooldownUntil: iso(r.cooldownUntil), lastError: r.lastError, lastErrorAt: iso(r.lastErrorAt), lastUsedAt: iso(r.lastUsedAt),
  successCount: r.successCount, failureCount: r.failureCount, createdAt: iso(r.createdAt), isActive: active === r.id,
});

adminServerKeys.get("/", async (c) => {
  const db = c.get("db");
  const rows = await db.select().from(serverKeys).orderBy(asc(serverKeys.priority), asc(serverKeys.createdAt));
  const settings = await getSettings(db);
  const providers = await Promise.all(POOL_PROVIDERS.map(async (p) => {
    const active = (await candidates(c.env, p))[0]?.ref;
    const e = envKey(c.env, p);
    const es = envState.get(p);
    return {
      provider: p,
      label: POOL_LABEL[p],
      envKey: {
        configured: Boolean(e), keyHint: e ? keyHint(e) : null,
        status: !e ? "missing" : es?.invalid ? "invalid" : es && es.until > Date.now() ? "cooldown" : "active",
        cooldownUntil: es && !es.invalid && es.until > Date.now() ? new Date(es.until).toISOString() : null,
        lastError: es?.error ?? null, isActive: active === `env:${p}`,
      },
      keys: rows.filter((r) => r.provider === p).map((r) => row(r, active)),
    };
  }));
  return c.json({ autoFailover: settings.keyFailover !== false, providers });
});

const addBody = z.object({
  provider: z.enum(["groq", "gemini", "openai"]),
  label: z.string().trim().min(1).max(60),
  apiKey: z.string().trim().min(10).max(500),
  makeActive: z.boolean().optional(),
});

adminServerKeys.post("/", requireOwner, requireElevated, zValidator("json", addBody), async (c) => {
  const db = c.get("db");
  const b = c.req.valid("json");
  const test = await testKey(b.provider, b.apiKey);
  if (!test.ok) {
    await auditAs(c, "server_key.add_failed", "server_key", undefined, { provider: b.provider, label: b.label, status: test.status });
    return c.json({ error: `${POOL_LABEL[b.provider]} rejected this key: ${test.status ? providerErrorMessage(test.status, POOL_LABEL[b.provider]) : test.message}` }, 422);
  }
  const [{ min, max } = { min: 100, max: 100 }] = await db.select({
    min: sql<number>`coalesce(min(${serverKeys.priority}), 100)::int`, max: sql<number>`coalesce(max(${serverKeys.priority}), 90)::int`,
  }).from(serverKeys).where(eq(serverKeys.provider, b.provider));
  const id = crypto.randomUUID();
  const { ciphertext, iv } = await encryptSecret(b.apiKey, c.env.KEY_ENCRYPTION_SECRET, poolAad(id));
  const [inserted] = await db.insert(serverKeys).values({
    id, provider: b.provider, label: b.label, ciphertext, iv, keyHint: keyHint(b.apiKey),
    priority: b.makeActive ? min - 10 : max + 10, createdBy: c.get("admin").email,
  }).returning();
  invalidatePool(b.provider);
  await auditAs(c, "server_key.added", "server_key", id, { provider: b.provider, label: b.label, keyHint: inserted!.keyHint, makeActive: Boolean(b.makeActive) });
  const active = (await candidates(c.env, b.provider))[0]?.ref;
  return c.json({ key: row(inserted!, active) }, 201);
});

async function load(c: { get: (k: "db") => AdminEnv["Variables"]["db"] }, id: string) {
  if (!isUuid(id)) return null;
  const [r] = await c.get("db").select().from(serverKeys).where(eq(serverKeys.id, id)).limit(1);
  return r ?? null;
}

/** Manual switch: this key serves next. Enables it and clears any cooldown or invalid mark. */
adminServerKeys.post("/:id/activate", requireOwner, async (c) => {
  const db = c.get("db");
  const r = await load(c, c.req.param("id"));
  if (!r) return c.json({ error: "Key not found." }, 404);
  const [{ min } = { min: 100 }] = await db.select({ min: sql<number>`coalesce(min(${serverKeys.priority}), 100)::int` }).from(serverKeys).where(eq(serverKeys.provider, r.provider));
  await db.update(serverKeys).set({ priority: Math.min(min - 10, r.priority), enabled: true, status: "active", cooldownUntil: null, updatedAt: new Date() }).where(eq(serverKeys.id, r.id));
  invalidatePool(r.provider as PoolProvider);
  await auditAs(c, "server_key.activated", "server_key", r.id, { provider: r.provider, label: r.label });
  return c.json({ ok: true });
});

adminServerKeys.post("/:id/test", async (c) => {
  const db = c.get("db");
  const r = await load(c, c.req.param("id"));
  if (!r) return c.json({ error: "Key not found." }, 404);
  const p = r.provider as PoolProvider;
  const apiKey = await decryptSecret(r.ciphertext, r.iv, c.env.KEY_ENCRYPTION_SECRET, poolAad(r.id));
  const t = await testKey(p, apiKey);
  if (t.ok) {
    await db.update(serverKeys).set({ status: "active", cooldownUntil: null, lastError: null, updatedAt: new Date() }).where(eq(serverKeys.id, r.id));
    await reportSuccess(c.env, p, r.id);
    invalidatePool(p);
  } else if (t.status && classifyFailure(t.status, t.message)) {
    await reportFailure(c.env, p, r.id, t.status, t.message);
  }
  await auditAs(c, "server_key.tested", "server_key", r.id, { provider: p, ok: t.ok });
  return c.json({ ok: t.ok, message: t.ok ? `${r.label} works.` : `${POOL_LABEL[p]}: ${t.status ? providerErrorMessage(t.status, POOL_LABEL[p]) : t.message}` });
});

adminServerKeys.patch("/:id", requireOwner, zValidator("json", z.object({ label: z.string().trim().min(1).max(60).optional(), enabled: z.boolean().optional() })), async (c) => {
  const r = await load(c, c.req.param("id"));
  if (!r) return c.json({ error: "Key not found." }, 404);
  const b = c.req.valid("json");
  await c.get("db").update(serverKeys).set({
    ...(b.label ? { label: b.label } : {}), ...(b.enabled !== undefined ? { enabled: b.enabled, ...(b.enabled ? { status: "active", cooldownUntil: null } : {}) } : {}),
    updatedAt: new Date(),
  }).where(eq(serverKeys.id, r.id));
  invalidatePool(r.provider as PoolProvider);
  await auditAs(c, b.enabled === false ? "server_key.paused" : b.enabled ? "server_key.resumed" : "server_key.renamed", "server_key", r.id, { provider: r.provider, ...b });
  return c.json({ ok: true });
});

adminServerKeys.delete("/:id", requireOwner, requireElevated, async (c) => {
  const r = await load(c, c.req.param("id"));
  if (!r) return c.json({ error: "Key not found." }, 404);
  await c.get("db").delete(serverKeys).where(eq(serverKeys.id, r.id));
  invalidatePool(r.provider as PoolProvider);
  await auditAs(c, "server_key.deleted", "server_key", r.id, { provider: r.provider, label: r.label, keyHint: r.keyHint });
  return c.json({ ok: true });
});

adminServerKeys.put("/settings", requireOwner, requireElevated, zValidator("json", z.object({ autoFailover: z.boolean() })), async (c) => {
  const { autoFailover } = c.req.valid("json");
  const s = await saveSettings(c.get("db"), { keyFailover: autoFailover }, c.get("admin").email);
  await auditAs(c, "server_key.auto_failover", "settings", undefined, { autoFailover });
  return c.json({ autoFailover: s.keyFailover !== false });
});
