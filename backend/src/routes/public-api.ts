import { zValidator } from "@hono/zod-validator";
import { and, count, eq, gt, isNull, sql } from "drizzle-orm";
import { Hono } from "hono";
import { createMiddleware } from "hono/factory";
import { z } from "zod";
import { agentApiKeys, agents, usageLogs, user, type ApiKeySettings } from "../db/schema";
import type { AppEnv } from "../env";
import { sha256Hex } from "../lib/crypto";
import { HttpError } from "../lib/errors";
import { getAdapter, isFreeProvider } from "../providers";
import { collect, type ChatMessage } from "../providers/types";
import { resolveCredentials } from "../services/credentials";
import { extractText } from "../services/extract";
import { consumeFree } from "../services/free-tier";
import { buildSystemPrompt, logEvent, retrieveContext, type Agent } from "../services/learning";
import { ingest } from "../services/rag";
import { gradeResume } from "../services/resume";
import { safeErrorMessage, sseChannel } from "../services/stream";
import { webSearch } from "../services/websearch";
import { getSettings } from "../services/settings";

interface KeyCtx {
  id: string;
  scopes: string[];
  settings: ApiKeySettings;
}
type PublicEnv = AppEnv & { Variables: AppEnv["Variables"] & { agent: Agent; key: KeyCtx } };

/**
 * OpenAI-compatible endpoint for the user's own apps:
 *   baseURL = https://<worker>/api/v1, apiKey = nx_live_…  ("model" is ignored; the key picks the agent)
 * Each key carries its own scopes and limits, configured in the agent's API tab.
 */
export const publicApi = new Hono<PublicEnv>();

const err = (message: string, type = "invalid_request_error") => ({ error: { message, type } });

const apiKeyAuth = createMiddleware<PublicEnv>(async (c, next) => {
  const token = c.req.header("authorization")?.replace(/^Bearer\s+/i, "").trim();
  if (!token?.startsWith("nx_live_")) return c.json(err("Missing or malformed API key"), 401);
  const db = c.get("db");
  const [row] = await db.select({ key: agentApiKeys, agent: agents, ownerBanned: user.banned }).from(agentApiKeys)
    .innerJoin(agents, eq(agents.id, agentApiKeys.agentId))
    .innerJoin(user, eq(user.id, agents.userId))
    .where(and(eq(agentApiKeys.keyHash, await sha256Hex(token)), isNull(agentApiKeys.revokedAt))).limit(1);
  if (!row) return c.json(err("Invalid or revoked API key"), 401);
  if (row.key.expiresAt && row.key.expiresAt < new Date()) return c.json(err("This API key has expired"), 401);
  if (row.ownerBanned) return c.json(err("This API key's account is suspended", "permission_error"), 403);
  const appSettings = await getSettings(db);
  if (appSettings.maintenanceMode) return c.json(err(appSettings.maintenanceMessage, "service_unavailable"), 503);
  const s = row.key.settings ?? {};
  const origin = c.req.header("origin");
  if (origin && s.allowedOrigins?.length && !s.allowedOrigins.includes(origin)) {
    return c.json(err(`Origin ${origin} isn't allowed for this key`, "permission_error"), 403);
  }
  if (c.env.RATE_LIMITER && !(await c.env.RATE_LIMITER.limit({ key: `api:${row.key.id}` })).success) {
    return c.json(err("Rate limit exceeded", "rate_limit_error"), 429);
  }
  if (s.rateLimitPerMinute || s.dailyCap) {
    const [[minute], [day]] = await Promise.all([
      s.rateLimitPerMinute ? db.select({ n: count() }).from(usageLogs).where(and(eq(usageLogs.apiKeyId, row.key.id), gt(usageLogs.createdAt, sql`now() - interval '1 minute'`))) : Promise.resolve([{ n: 0 }]),
      s.dailyCap ? db.select({ n: count() }).from(usageLogs).where(and(eq(usageLogs.apiKeyId, row.key.id), gt(usageLogs.createdAt, sql`date_trunc('day', now())`))) : Promise.resolve([{ n: 0 }]),
    ]);
    if (s.rateLimitPerMinute && (minute?.n ?? 0) >= s.rateLimitPerMinute) return c.json(err(`This key allows ${s.rateLimitPerMinute} requests per minute`, "rate_limit_error"), 429);
    if (s.dailyCap && (day?.n ?? 0) >= s.dailyCap) return c.json(err(`This key's daily cap of ${s.dailyCap} requests is used up`, "rate_limit_error"), 429);
  }
  c.set("agent", row.agent);
  c.set("key", { id: row.key.id, scopes: row.key.scopes ?? ["chat"], settings: s });
  await next();
});

const requireScope = (scope: string) => createMiddleware<PublicEnv>(async (c, next) => {
  if (!c.get("key").scopes.includes(scope)) return c.json(err(`This key doesn't have the “${scope}” scope`, "permission_error"), 403);
  await next();
});

publicApi.use("*", apiKeyAuth);

function record(c: { get: PublicEnv["Variables"] extends infer V ? <K extends keyof V>(k: K) => V[K] : never }, status: string, started: number) {
  const agent = c.get("agent");
  const db = c.get("db");
  return Promise.all([
    db.update(agentApiKeys).set({ requestCount: sql`${agentApiKeys.requestCount} + 1`, lastUsedAt: new Date() }).where(eq(agentApiKeys.id, c.get("key").id)),
    db.insert(usageLogs).values({ userId: agent.userId, agentId: agent.id, source: "api", provider: agent.provider, model: agent.model, status, durationMs: Date.now() - started, apiKeyId: c.get("key").id }),
  ]);
}

publicApi.get("/models", (c) => {
  const a = c.get("agent");
  return c.json({ object: "list", data: [{ id: a.id, object: "model", owned_by: "nexora", name: a.name }] });
});

const chatBody = z.object({
  messages: z.array(z.object({ role: z.enum(["system", "user", "assistant"]), content: z.string().max(32_000) })).min(1).max(50),
  stream: z.boolean().optional(),
  temperature: z.number().min(0).max(2).optional(),
  max_tokens: z.number().int().min(1).max(8192).optional(),
  model: z.string().optional(),
});

publicApi.post("/chat/completions", requireScope("chat"), zValidator("json", chatBody), async (c) => {
  const db = c.get("db");
  const agent = c.get("agent");
  const { settings } = c.get("key");
  const req = c.req.valid("json");
  const started = Date.now();
  const lastUser = [...req.messages].reverse().find((m) => m.role === "user")?.content ?? "";
  const [ctx, web] = await Promise.all([
    retrieveContext(db, c.env, agent, lastUser),
    settings.webSearch ? webSearch(lastUser).catch(() => null) : Promise.resolve(null),
  ]);
  if (web?.results.length) ctx.web = web.results;
  const system = buildSystemPrompt(agent, ctx);
  const callerSystem = settings.allowSystemPrompt === false ? "" : req.messages.filter((m) => m.role === "system").map((m) => m.content).join("\n\n");
  const prompt: ChatMessage[] = [
    { role: "system", content: callerSystem ? `${system}\n\n## Instructions from the calling app\n${callerSystem}` : system },
    ...req.messages.filter((m) => m.role !== "system"),
  ];
  const adapter = getAdapter(agent.provider, c.env);
  const id = `chatcmpl-${crypto.randomUUID()}`;
  const created = Math.floor(Date.now() / 1000);
  let creds;
  try {
    if (isFreeProvider(agent.provider)) await consumeFree(db, c.env, agent.userId);
    creds = await resolveCredentials(db, c.env, agent.userId, agent.provider);
  } catch (e) {
    return c.json(err(safeErrorMessage(e, adapter.label), "provider_error"), e instanceof HttpError && e.status === 429 ? 429 : 424);
  }
  const maxTokens = Math.min(req.max_tokens ?? settings.maxTokens ?? 4096, settings.maxTokens ?? 8192);
  const chatReq = { model: agent.model, messages: prompt, temperature: settings.temperature ?? req.temperature ?? agent.temperature, maxTokens };
  const citations = { knowledge: ctx.knowledge.map((k) => k.title), web: (web?.results ?? []).map((r) => ({ title: r.title, url: r.url })) };

  if (!req.stream) {
    try {
      const content = await collect(adapter.stream(chatReq, creds));
      c.executionCtx.waitUntil(record(c, "complete", started));
      return c.json({ id, object: "chat.completion", created, model: agent.id,
        choices: [{ index: 0, message: { role: "assistant", content }, finish_reason: "stop" }], nexora: { citations } });
    } catch (e) {
      c.executionCtx.waitUntil(record(c, "error", started));
      return c.json(err(safeErrorMessage(e, adapter.label), "provider_error"), 502);
    }
  }

  const ch = sseChannel(c.req.raw.signal);
  const chunk = (delta: Record<string, string>, finish: string | null = null) =>
    `data: ${JSON.stringify({ id, object: "chat.completion.chunk", created, model: agent.id, choices: [{ index: 0, delta, finish_reason: finish }] })}\n\n`;
  c.executionCtx.waitUntil((async () => {
    let status = "complete";
    await ch.sendRaw(chunk({ role: "assistant" }));
    try {
      for await (const d of adapter.stream({ ...chatReq, signal: ch.abort.signal }, creds)) {
        await ch.sendRaw(chunk({ content: d }));
        if (ch.clientGone) { status = "stopped"; break; }
      }
      await ch.sendRaw(chunk({}, "stop"));
    } catch (e) {
      status = ch.clientGone ? "stopped" : "error";
      await ch.sendRaw(`data: ${JSON.stringify(err(safeErrorMessage(e, adapter.label), "provider_error"))}\n\n`);
    }
    await ch.sendRaw("data: [DONE]\n\n");
    await ch.close();
    await record(c, status, started);
  })());
  return ch.response();
});

/** Push knowledge from your own tools (used by `rabbit knowledge push` and `rabbit github import`). */
publicApi.post("/knowledge", requireScope("knowledge:write"), zValidator("json", z.object({
  title: z.string().trim().min(1).max(200),
  content: z.string().min(1).max(900_000),
  sourceType: z.enum(["text", "file", "github", "cli"]).default("cli"),
})), async (c) => {
  const agent = c.get("agent");
  const body = c.req.valid("json");
  const r = await ingest(c.get("db"), c.env, { agentId: agent.id, userId: agent.userId, title: body.title, sourceType: body.sourceType, text: body.content });
  await logEvent(c.get("db"), agent, "knowledge", `Received “${body.title}” via API (${r.chunks} passages)`);
  return c.json({ id: r.source?.id, chunks: r.chunks, embedded: r.embedded }, 201);
});

publicApi.post("/knowledge/upload", requireScope("knowledge:write"), async (c) => {
  const agent = c.get("agent");
  const form = await c.req.parseBody();
  const file = form["file"];
  if (!(file instanceof File)) return c.json(err("Attach a file in the “file” field"), 400);
  const text = await extractText(file.name, new Uint8Array(await file.arrayBuffer()));
  const r = await ingest(c.get("db"), c.env, { agentId: agent.id, userId: agent.userId, title: file.name, sourceType: "file", text });
  await logEvent(c.get("db"), agent, "knowledge", `Received file “${file.name}” via API`);
  return c.json({ id: r.source?.id, chunks: r.chunks, embedded: r.embedded }, 201);
});

/** Grade a resume with this agent (multipart: file, jobDescription?, githubUsername?). */
publicApi.post("/resume/grade", requireScope("resume:grade"), async (c) => {
  const agent = c.get("agent");
  const started = Date.now();
  const form = await c.req.parseBody();
  const file = form["file"];
  if (!(file instanceof File)) return c.json(err("Attach the resume in the “file” field"), 400);
  const text = await extractText(file.name, new Uint8Array(await file.arrayBuffer()));
  const str = (v: unknown) => (typeof v === "string" && v.trim() ? v.trim() : null);
  const row = await gradeResume(c.get("db"), c.env, {
    userId: agent.userId, agent, fileName: file.name, resumeText: text,
    jobDescription: str(form["jobDescription"]), githubUsername: str(form["githubUsername"]),
  });
  c.executionCtx.waitUntil(record(c, "complete", started));
  return c.json({ id: row.id, overall: row.overall, result: row.result });
});
