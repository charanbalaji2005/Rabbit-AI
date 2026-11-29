import { describe, expect, it } from "vitest";
import type { Env } from "../src/env";
import { ProviderError } from "../src/lib/errors";
import type { ChatRequest, Credentials, ProviderAdapter } from "../src/providers/types";
import { collect } from "../src/providers/types";
import { PooledAdapter, candidates, classifyFailure, envState } from "../src/services/key-pool";

// No reachable database: the pool falls back to env keys only (and DB writes fail silently).
const env = { DATABASE_URL: "postgresql://u:p@127.0.0.1:1/none", KEY_ENCRYPTION_SECRET: btoa("k".repeat(32)), GROQ_API_KEY: "env-groq-key" } as unknown as Env;

/** Fake provider: each key behaves as scripted. */
function fake(behaviour: Record<string, "ok" | number>): ProviderAdapter & { used: string[] } {
  const used: string[] = [];
  return {
    id: "free", label: "Fake", used,
    async *stream(_req: ChatRequest, creds: Credentials) {
      used.push(creds.apiKey);
      const b = behaviour[creds.apiKey];
      if (b !== "ok") throw new ProviderError(b as number, b === 429 ? "Rate limit reached for model" : `HTTP ${b}`);
      yield "Hello";
      yield " world";
    },
    async test() {},
    async listModels() { return []; },
  };
}
const req: ChatRequest = { model: "m", messages: [{ role: "user", content: "hi" }] };

describe("key pool failover", () => {
  it("moves on to the next key when one is rate-limited, without the user seeing an error", async () => {
    const inner = fake({ k1: 429, k2: "ok" });
    const a = new PooledAdapter(inner, "groq", env, async () => [{ ref: "11111111-1111-1111-1111-111111111111", apiKey: "k1" }, { ref: "env:groq", apiKey: "k2" }]);
    expect(await collect(a.stream(req, { apiKey: "server-pool" }))).toBe("Hello world");
    expect(inner.used).toEqual(["k1", "k2"]);
  });

  it("does not retry errors another key can't fix (bad request)", async () => {
    const inner = fake({ k1: 400, k2: "ok" });
    const a = new PooledAdapter(inner, "groq", env, async () => [{ ref: "a", apiKey: "k1" }, { ref: "b", apiKey: "k2" }]);
    await expect(collect(a.stream(req, { apiKey: "x" }))).rejects.toMatchObject({ status: 400 });
    expect(inner.used).toEqual(["k1"]);
  });

  it("surfaces the last provider error when every key fails", async () => {
    const inner = fake({ k1: 429, k2: 402 });
    const a = new PooledAdapter(inner, "groq", env, async () => [{ ref: "a1111111-1111-1111-1111-111111111111", apiKey: "k1" }, { ref: "b1111111-1111-1111-1111-111111111111", apiKey: "k2" }]);
    await expect(collect(a.stream(req, { apiKey: "x" }))).rejects.toMatchObject({ status: 402 });
  });

  it("rests a rejected environment key and stops offering it", async () => {
    envState.clear();
    expect((await candidates(env, "groq")).map((c) => c.ref)).toEqual(["env:groq"]);
    const a = new PooledAdapter(fake({ "env-groq-key": 401 }), "groq", env);
    await expect(collect(a.stream(req, { apiKey: "x" }))).rejects.toMatchObject({ status: 401 });
    expect(envState.get("groq")?.invalid).toBe(true);
    expect(await candidates(env, "groq")).toEqual([]);
    await expect(collect(new PooledAdapter(fake({}), "groq", env).stream(req, { apiKey: "x" }))).rejects.toMatchObject({ status: 503 });
    envState.clear();
  });

  it("classifies provider errors", () => {
    expect(classifyFailure(429, "Rate limit reached")).toEqual({ invalid: false, restMs: 60_000 });
    expect(classifyFailure(429, "You exceeded your current quota")).toEqual({ invalid: false, restMs: 3_600_000 });
    expect(classifyFailure(403, "RESOURCE_EXHAUSTED: quota")).toEqual({ invalid: false, restMs: 3_600_000 });
    expect(classifyFailure(401, "Invalid API key")).toEqual({ invalid: true });
    expect(classifyFailure(402, "insufficient balance")).toEqual({ invalid: false, restMs: 6 * 3_600_000 });
    expect(classifyFailure(503, "overloaded")).toEqual({ invalid: false, restMs: 30_000 });
    expect(classifyFailure(400, "bad request")).toBeNull();
    expect(classifyFailure(404, "model not found")).toBeNull();
  });
});
