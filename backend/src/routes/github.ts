import { zValidator } from "@hono/zod-validator";
import { and, eq } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { providerKeys } from "../db/schema";
import type { AppEnv } from "../env";
import { encryptSecret, keyHint } from "../lib/crypto";
import { vaultAad } from "../services/credentials";
import { gh, githubProfile, githubToken } from "../services/github";
import { looksTimeSensitive, webSearch } from "../services/websearch";

export const github = new Hono<AppEnv>();

/** Connect with a fine-grained personal access token (read-only Contents + Metadata is enough). */
github.put("/github/token", zValidator("json", z.object({ token: z.string().trim().min(20).max(300) })), async (c) => {
  const user = c.get("user");
  const { token } = c.req.valid("json");
  const me = await gh<{ login: string }>("/user", token);
  const { ciphertext, iv } = await encryptSecret(token, c.env.KEY_ENCRYPTION_SECRET, vaultAad(user.id, "github"));
  await c.get("db").insert(providerKeys).values({ userId: user.id, provider: "github", ciphertext, iv, keyHint: keyHint(token), baseUrl: me.login })
    .onConflictDoUpdate({ target: [providerKeys.userId, providerKeys.provider], set: { ciphertext, iv, keyHint: keyHint(token), baseUrl: me.login, updatedAt: new Date() } });
  return c.json({ connected: true, login: me.login });
});

github.delete("/github/token", async (c) => {
  await c.get("db").delete(providerKeys).where(and(eq(providerKeys.userId, c.get("user").id), eq(providerKeys.provider, "github")));
  return c.json({ connected: false });
});

github.get("/github/status", async (c) => {
  const [row] = await c.get("db").select({ login: providerKeys.baseUrl, hint: providerKeys.keyHint }).from(providerKeys)
    .where(and(eq(providerKeys.userId, c.get("user").id), eq(providerKeys.provider, "github"))).limit(1);
  return c.json({ connected: Boolean(row), login: row?.login ?? null, hint: row?.hint ?? null });
});

github.get("/github/repos", async (c) => {
  const token = await githubToken(c.get("db"), c.env, c.get("user").id);
  const user = c.req.query("user");
  const path = token && !user ? "/user/repos?sort=pushed&per_page=50&affiliation=owner,collaborator" : `/users/${encodeURIComponent(user ?? "")}/repos?sort=pushed&per_page=50`;
  const repos = await gh<{ full_name: string; description: string | null; private: boolean; stargazers_count: number; language: string | null; pushed_at: string }[]>(path, token);
  return c.json({ repos: repos.map((r) => ({ fullName: r.full_name, description: r.description, private: r.private, stars: r.stargazers_count, language: r.language, pushedAt: r.pushed_at })) });
});

github.get("/github/profile/:username", async (c) => {
  return c.json({ profile: await githubProfile(c.req.param("username"), await githubToken(c.get("db"), c.env, c.get("user").id)) });
});

github.get("/search", zValidator("query", z.object({ q: z.string().trim().min(2).max(300) })), async (c) => {
  const q = c.req.valid("query").q;
  return c.json({ ...(await webSearch(q)), timeSensitive: looksTimeSensitive(q) });
});
