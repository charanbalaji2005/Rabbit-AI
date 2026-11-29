/**
 * Server AI key pool with automatic failover.
 *
 * The free tier runs on the server's own keys (Groq, Gemini, OpenAI). Each provider can have several
 * keys (managed in the admin panel) tried in priority order, with the environment key as the last
 * fallback. When a key fails before any output is streamed (rate limit, exhausted quota, billing,
 * rejected key, provider outage), it is rested or marked invalid and the request moves to the next
 * key, so users don't see the error.
 */
import { asc, eq, sql } from "drizzle-orm";
import { getDb } from "../db/client";
import { serverKeys } from "../db/schema";
import type { Env } from "../env";
import { decryptSecret } from "../lib/crypto";
import { HttpError, ProviderError } from "../lib/errors";
import type { ChatRequest, Credentials, ProviderAdapter } from "../providers/types";
import { getSettings } from "./settings";

export type PoolProvider = "groq" | "gemini" | "openai";
export const POOL_PROVIDERS: PoolProvider[] = ["groq", "gemini", "openai"];
export const POOL_LABEL: Record<PoolProvider, string> = { groq: "Groq", gemini: "Google Gemini", openai: "OpenAI" };
/** Which pool backs each free-tier provider id. */
export const POOL_OF: Record<string, PoolProvider | undefined> = { free: "groq", "free-gemini": "gemini", "free-openai": "openai" };
const ENV_VAR = { groq: "GROQ_API_KEY", gemini: "GEMINI_API_KEY", openai: "OPENAI_API_KEY" } as const;

export const envKey = (env: Env, p: PoolProvider) => (env[ENV_VAR[p]] as string | undefined)?.trim() || undefined;
export const poolAad = (id: string) => `rabbit-server-key:v1:${id}`;

interface PoolRow {
  id: string;
  apiKey: string;
  status: string;
  cooldownUntil: number | null;
}

export interface Candidate {
  /** A server_keys id, or "env:<provider>" for the environment key. */
  ref: string;
  apiKey: string;
}

/** The environment key's state lives in memory (it isn't in the database). */
export const envState = new Map<PoolProvider, { until: number; invalid: boolean; error: string; at: number }>();
const cache = new Map<PoolProvider, { at: number; rows: PoolRow[] }>();
const CACHE_MS = 15_000;

export function invalidatePool(p?: PoolProvider) {
  if (p) cache.delete(p);
  else cache.clear();
}

async function poolRows(env: Env, p: PoolProvider): Promise<PoolRow[]> {
  const hit = cache.get(p);
  if (hit && Date.now() - hit.at < CACHE_MS) return hit.rows;
  let rows: PoolRow[] = [];
  try {
    const db = getDb(env.DATABASE_URL);
    const found = await db.select().from(serverKeys)
      .where(sql`${serverKeys.provider} = ${p} and ${serverKeys.enabled}`).orderBy(asc(serverKeys.priority), asc(serverKeys.createdAt));
    rows = (await Promise.all(found.map(async (r) => {
      try {
        return { id: r.id, apiKey: await decryptSecret(r.ciphertext, r.iv, env.KEY_ENCRYPTION_SECRET, poolAad(r.id)), status: r.status, cooldownUntil: r.cooldownUntil?.getTime() ?? null };
      } catch {
        return null; // unreadable (secret rotated): skip it
      }
    }))).filter((r): r is PoolRow => r !== null);
  } catch {
    rows = []; // table not migrated yet, or the database is unreachable: env key only
  }
  cache.set(p, { at: Date.now(), rows });
  return rows;
}

async function failoverEnabled(env: Env) {
  try {
    return (await getSettings(getDb(env.DATABASE_URL))).keyFailover !== false;
  } catch {
    return true;
  }
}

/** Keys to try, best first: healthy pool keys by priority, then the env key. */
export async function candidates(env: Env, p: PoolProvider): Promise<Candidate[]> {
  const now = Date.now();
  const rows = await poolRows(env, p);
  const e = envKey(env, p);
  const es = envState.get(p);
  const resting = (r: PoolRow) => r.status === "invalid" || (r.cooldownUntil !== null && r.cooldownUntil > now);
  const list: Candidate[] = rows.filter((r) => !resting(r)).map((r) => ({ ref: r.id, apiKey: r.apiKey }));
  if (e && !(es && (es.invalid || es.until > now))) list.push({ ref: `env:${p}`, apiKey: e });
  if (!list.length) {
    // Everything is resting: rather than fail, try whichever key recovers soonest (never invalid ones).
    const waiting = [
      ...rows.filter((r) => r.status !== "invalid").map((r) => ({ ref: r.id, apiKey: r.apiKey, until: r.cooldownUntil ?? 0 })),
      ...(e && !es?.invalid ? [{ ref: `env:${p}`, apiKey: e, until: es?.until ?? 0 }] : []),
    ].sort((a, b) => a.until - b.until);
    if (waiting[0]) list.push({ ref: waiting[0].ref, apiKey: waiting[0].apiKey });
  }
  return (await failoverEnabled(env)) ? list : list.slice(0, 1);
}

export async function serverKey(env: Env, p: PoolProvider): Promise<string | undefined> {
  return (await candidates(env, p))[0]?.apiKey;
}

export async function hasServerKey(env: Env, p: PoolProvider): Promise<boolean> {
  return Boolean(envKey(env, p)) || (await poolRows(env, p)).length > 0;
}

export async function anyServerKey(env: Env): Promise<boolean> {
  for (const p of POOL_PROVIDERS) if (await hasServerKey(env, p)) return true;
  return false;
}

/**
 * Decides whether an error means "this key can't serve right now" (try the next one) and for how long.
 * Returns null for errors another key wouldn't fix (bad request, unknown model…).
 */
export function classifyFailure(status: number, message: string): { invalid: true } | { invalid: false; restMs: number } | null {
  const quota = /quota|exceeded your current|insufficient_quota|billing|credit|per day|daily limit|resource_exhausted|tokens per day/i.test(message);
  if (status === 401) return { invalid: true };
  if (status === 403) return quota ? { invalid: false, restMs: 3_600_000 } : { invalid: true };
  if (status === 402) return { invalid: false, restMs: 6 * 3_600_000 };
  if (status === 429) return { invalid: false, restMs: quota ? 3_600_000 : 60_000 };
  if (status >= 500) return { invalid: false, restMs: 30_000 };
  return null;
}

export async function reportFailure(env: Env, p: PoolProvider, ref: string, status: number, message: string) {
  const c = classifyFailure(status, message);
  if (!c) return;
  const error = `HTTP ${status}: ${message}`.slice(0, 300);
  if (ref.startsWith("env:")) {
    envState.set(p, { until: c.invalid ? Number.MAX_SAFE_INTEGER : Date.now() + c.restMs, invalid: c.invalid, error, at: Date.now() });
  } else {
    try {
      await getDb(env.DATABASE_URL).update(serverKeys).set({
        status: c.invalid ? "invalid" : "cooldown",
        cooldownUntil: c.invalid ? null : new Date(Date.now() + c.restMs),
        lastError: error, lastErrorAt: new Date(), failureCount: sql`${serverKeys.failureCount} + 1`, updatedAt: new Date(),
      }).where(eq(serverKeys.id, ref));
    } catch (e) {
      console.error("key pool: failed to record failure", e instanceof Error ? e.message : e);
    }
  }
  invalidatePool(p);
  console.warn(`key pool: ${p} key ${ref.startsWith("env:") ? "env" : ref.slice(0, 8)} ${c.invalid ? "invalid" : `resting ${Math.round(c.restMs / 1000)}s`} (${status})`);
}

export async function reportSuccess(env: Env, p: PoolProvider, ref: string) {
  if (ref.startsWith("env:")) {
    envState.delete(p);
    return;
  }
  try {
    await getDb(env.DATABASE_URL).update(serverKeys).set({
      successCount: sql`${serverKeys.successCount} + 1`, lastUsedAt: new Date(), status: "active", cooldownUntil: null,
    }).where(eq(serverKeys.id, ref));
  } catch {
    /* stats only */
  }
}

/**
 * Wraps a provider adapter so every call goes through the pool. A key that fails before the
 * first token is reported and the call is retried on the next key; once output starts, it streams.
 */
export class PooledAdapter implements ProviderAdapter {
  readonly id: string;
  readonly label: string;
  constructor(
    private readonly inner: ProviderAdapter,
    private readonly pool: PoolProvider,
    private readonly env: Env,
    /** Injectable for tests; defaults to the live pool. */
    private readonly source: () => Promise<Candidate[]> = () => candidates(env, pool),
  ) {
    this.id = inner.id;
    this.label = inner.label;
  }

  private async keys(): Promise<Candidate[]> {
    const list = await this.source();
    if (!list.length) {
      throw new HttpError(503, `Every ${POOL_LABEL[this.pool]} key on this server is unavailable right now (rejected or out of quota). Try another model, or ask the admin to add a key.`);
    }
    return list;
  }

  async *stream(req: ChatRequest, _creds: Credentials): AsyncGenerator<string> {
    let last: unknown;
    for (const c of await this.keys()) {
      const gen = this.inner.stream(req, { apiKey: c.apiKey });
      let first: IteratorResult<string>;
      try {
        first = await gen.next();
      } catch (e) {
        if (e instanceof ProviderError && classifyFailure(e.status, e.message)) {
          await reportFailure(this.env, this.pool, c.ref, e.status, e.message);
          last = e;
          continue;
        }
        throw e;
      }
      void reportSuccess(this.env, this.pool, c.ref);
      if (!first.done) yield first.value;
      yield* gen;
      return;
    }
    throw last ?? new HttpError(503, `Every ${POOL_LABEL[this.pool]} key is busy right now. Try again in a minute.`);
  }

  private async firstWorking<T>(fn: (creds: Credentials) => Promise<T>): Promise<T> {
    let last: unknown;
    for (const c of await this.keys()) {
      try {
        return await fn({ apiKey: c.apiKey });
      } catch (e) {
        if (e instanceof ProviderError && classifyFailure(e.status, e.message)) {
          await reportFailure(this.env, this.pool, c.ref, e.status, e.message);
          last = e;
          continue;
        }
        throw e;
      }
    }
    throw last;
  }

  test(_creds: Credentials) {
    return this.firstWorking((creds) => this.inner.test(creds));
  }

  listModels(_creds: Credentials) {
    return this.firstWorking((creds) => this.inner.listModels(creds));
  }
}
