import { zValidator } from "@hono/zod-validator";
import { and, desc, eq, getTableColumns, isNull, sql } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { agentApiKeys, agentExamples, agentMemories, agents, knowledgeSources, learningEvents } from "../db/schema";
import type { AppEnv } from "../env";
import { randomToken, sha256Hex } from "../lib/crypto";
import { HttpError } from "../lib/errors";
import { ownedAgent } from "../lib/ownership";
import { ALL_PROVIDERS } from "../providers";
import { extractText } from "../services/extract";
import { fetchRepoFiles, githubToken } from "../services/github";
import { logEvent } from "../services/learning";
import { embed, ingest } from "../services/rag";

export const agentsRoute = new Hono<AppEnv>();

const agentBody = z.object({
  name: z.string().trim().min(1).max(60),
  description: z.string().trim().max(300).default(""),
  systemPrompt: z.string().max(8000).default(""),
  provider: z.enum(ALL_PROVIDERS),
  model: z.string().trim().min(1).max(200),
  temperature: z.number().min(0).max(2).default(0.7),
  color: z.enum(["aurora", "ember", "lagoon", "orchid", "graphite", "mint", "sunset", "midnight", "candy", "gold"]).default("aurora"),
  learningEnabled: z.boolean().default(true),
  memoryEnabled: z.boolean().default(true),
  learningMode: z.enum(["adaptive", "passive", "manual"]).default("adaptive"),
  avatarStyle: z.enum(["sphere", "cube", "blob", "saturn", "bunny", "capsule", "crystal"]).default("sphere"),
  webSearch: z.enum(["off", "auto", "always"]).default("auto"),
  autoRetrain: z.boolean().default(true),
});

const stats = {
  memoryCount: sql<number>`(select count(*)::int from agent_memories m where m.agent_id = ${agents.id} and m.enabled and m.status = 'active')`,
  suggestionCount: sql<number>`(select count(*)::int from agent_memories m where m.agent_id = ${agents.id} and m.status = 'suggested')`,
  exampleCount: sql<number>`(select count(*)::int from agent_examples e where e.agent_id = ${agents.id} and e.approved)`,
  knowledgeCount: sql<number>`(select count(*)::int from knowledge_sources k where k.agent_id = ${agents.id})`,
};

agentsRoute.get("/", async (c) => {
  const rows = await c.get("db").select({ ...getTableColumns(agents), ...stats }).from(agents)
    .where(eq(agents.userId, c.get("user").id)).orderBy(desc(agents.updatedAt));
  return c.json({ agents: rows });
});

agentsRoute.post("/", zValidator("json", agentBody), async (c) => {
  const [row] = await c.get("db").insert(agents).values({ ...c.req.valid("json"), userId: c.get("user").id }).returning();
  return c.json({ agent: row }, 201);
});

agentsRoute.get("/:id", async (c) => {
  const db = c.get("db");
  await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const [row] = await db.select({ ...getTableColumns(agents), ...stats }).from(agents).where(eq(agents.id, c.req.param("id")));
  return c.json({ agent: row });
});

agentsRoute.patch("/:id", zValidator("json", agentBody.partial()), async (c) => {
  const db = c.get("db");
  await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const [row] = await db.update(agents).set({ ...c.req.valid("json"), updatedAt: new Date() }).where(eq(agents.id, c.req.param("id"))).returning();
  return c.json({ agent: row });
});

agentsRoute.delete("/:id", async (c) => {
  const db = c.get("db");
  await ownedAgent(db, c.get("user").id, c.req.param("id"));
  await db.delete(agents).where(eq(agents.id, c.req.param("id")));
  return c.json({ deleted: true });
});

/* ---------- Knowledge ---------- */

agentsRoute.get("/:id/knowledge", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const rows = await db.select().from(knowledgeSources).where(eq(knowledgeSources.agentId, agent.id)).orderBy(desc(knowledgeSources.createdAt));
  return c.json({ sources: rows });
});

const knowledgeBody = z.object({
  title: z.string().trim().min(1).max(200),
  content: z.string().min(1).max(400_000),
  sourceType: z.enum(["text", "file"]).default("text"),
});

agentsRoute.post("/:id/knowledge", zValidator("json", knowledgeBody), async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const { title, content, sourceType } = c.req.valid("json");
  const r = await ingest(db, c.env, { agentId: agent.id, userId: agent.userId, title, sourceType, text: content });
  if (!r.source) throw new HttpError(422, "That source has no readable text.");
  await logEvent(db, agent, "knowledge", `Added knowledge “${title}” (${r.chunks} passages)`);
  return c.json({ source: r.source, chunks: r.chunks, embedded: r.embedded }, 201);
});

/** Multipart upload: PDF, DOCX, HTML, Markdown, text, CSV, JSON or code. */
agentsRoute.post("/:id/knowledge/upload", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const form = await c.req.parseBody();
  const file = form["file"];
  if (!(file instanceof File)) throw new HttpError(400, "Attach a file in the “file” field.");
  const text = await extractText(file.name, new Uint8Array(await file.arrayBuffer()));
  const r = await ingest(db, c.env, { agentId: agent.id, userId: agent.userId, title: file.name.slice(0, 200), sourceType: "file", text });
  await logEvent(db, agent, "knowledge", `Learned from file “${file.name}” (${r.chunks} passages)`);
  return c.json({ source: r.source, chunks: r.chunks, embedded: r.embedded }, 201);
});

/** Imports a GitHub repository's docs and code (ranked, size-limited) as knowledge. */
agentsRoute.post("/:id/knowledge/github", zValidator("json", z.object({ repo: z.string().trim().max(140), branch: z.string().max(100).optional() })), async (c) => {
  const db = c.get("db");
  const user = c.get("user");
  const agent = await ownedAgent(db, user.id, c.req.param("id"));
  const { repo, branch } = c.req.valid("json");
  const { ref, files, description } = await fetchRepoFiles(repo.replace(/^https:\/\/github\.com\//, "").replace(/\.git$/, ""), await githubToken(db, c.env, user.id), c.env, branch);
  if (!files.length) throw new HttpError(422, "No importable docs or source files were found in that repository.");
  const body = files.map((f) => `### FILE: ${f.path}\n${f.text}`).join("\n\n");
  const r = await ingest(db, c.env, { agentId: agent.id, userId: agent.userId, title: `${repo}@${ref}`, sourceType: "github", text: description ? `${repo}: ${description}\n\n${body}` : body });
  await logEvent(db, agent, "knowledge", `Imported ${files.length} files from GitHub ${repo}@${ref}`);
  return c.json({ source: r.source, chunks: r.chunks, files: files.map((f) => f.path), embedded: r.embedded }, 201);
});

agentsRoute.delete("/:id/knowledge/:sourceId", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  await db.delete(knowledgeSources).where(and(eq(knowledgeSources.id, c.req.param("sourceId")), eq(knowledgeSources.agentId, agent.id)));
  return c.json({ deleted: true });
});

/* ---------- Memories ---------- */

const memoryBody = z.object({
  content: z.string().trim().min(1).max(500),
  category: z.enum(["fact", "preference", "instruction", "lesson"]).default("fact"),
  enabled: z.boolean().default(true),
  pinned: z.boolean().default(false),
});

agentsRoute.get("/:id/memories", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const rows = await db.select({
    id: agentMemories.id, content: agentMemories.content, category: agentMemories.category, source: agentMemories.source,
    enabled: agentMemories.enabled, status: agentMemories.status, reason: agentMemories.reason, confidence: agentMemories.confidence,
    pinned: agentMemories.pinned, createdAt: agentMemories.createdAt,
  }).from(agentMemories).where(and(eq(agentMemories.agentId, agent.id), sql`${agentMemories.status} <> 'rejected'`))
    .orderBy(desc(agentMemories.pinned), desc(agentMemories.updatedAt));
  return c.json({ memories: rows });
});

agentsRoute.post("/:id/memories", zValidator("json", memoryBody), async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const body = c.req.valid("json");
  const [vec] = (await embed(c.env, [body.content])) ?? [];
  const [row] = await db.insert(agentMemories).values({ ...body, agentId: agent.id, userId: agent.userId, source: "manual", reason: "You added this.", embedding: vec ?? null })
    .returning({ id: agentMemories.id });
  await logEvent(db, agent, "memory", `You taught: ${body.content}`);
  return c.json({ memory: row }, 201);
});

agentsRoute.patch("/:id/memories/:memId", zValidator("json", memoryBody.partial().extend({ status: z.enum(["active", "rejected"]).optional() })), async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const body = c.req.valid("json");
  const embedding = body.content ? ((await embed(c.env, [body.content])) ?? [])[0] ?? null : undefined;
  const [row] = await db.update(agentMemories).set({ ...body, ...(embedding !== undefined ? { embedding } : {}), updatedAt: new Date() })
    .where(and(eq(agentMemories.id, c.req.param("memId")), eq(agentMemories.agentId, agent.id)))
    .returning({ id: agentMemories.id, content: agentMemories.content });
  if (!row) throw new HttpError(404, "Memory not found");
  if (body.status === "active") await logEvent(db, agent, "approved", `You approved: ${row.content}`);
  if (body.status === "rejected") await logEvent(db, agent, "rejected", `You rejected: ${row.content}`);
  return c.json({ memory: row });
});

/** Clears every learned (non-manual) memory, or all memories with ?all=true. */
agentsRoute.delete("/:id/memories", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const all = c.req.query("all") === "true";
  await db.delete(agentMemories).where(and(eq(agentMemories.agentId, agent.id), all ? sql`true` : sql`${agentMemories.source} <> 'manual'`));
  await logEvent(db, agent, "cleared", all ? "Cleared all memories" : "Cleared learned memories");
  return c.json({ cleared: true });
});

agentsRoute.get("/:id/events", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const rows = await db.select().from(learningEvents).where(eq(learningEvents.agentId, agent.id)).orderBy(desc(learningEvents.createdAt)).limit(100);
  return c.json({ events: rows });
});

agentsRoute.delete("/:id/memories/:memId", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  await db.delete(agentMemories).where(and(eq(agentMemories.id, c.req.param("memId")), eq(agentMemories.agentId, agent.id)));
  return c.json({ deleted: true });
});

/* ---------- Training examples ---------- */

const exampleBody = z.object({
  input: z.string().trim().min(1).max(8000),
  output: z.string().trim().min(1).max(16000),
  approved: z.boolean().default(true),
});

agentsRoute.get("/:id/examples", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  return c.json({ examples: await db.select().from(agentExamples).where(eq(agentExamples.agentId, agent.id)).orderBy(desc(agentExamples.createdAt)).limit(500) });
});

agentsRoute.post("/:id/examples", zValidator("json", exampleBody), async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const [row] = await db.insert(agentExamples).values({ ...c.req.valid("json"), agentId: agent.id, userId: agent.userId, source: "manual" }).returning();
  return c.json({ example: row }, 201);
});

agentsRoute.patch("/:id/examples/:exId", zValidator("json", exampleBody.partial()), async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const [row] = await db.update(agentExamples).set(c.req.valid("json"))
    .where(and(eq(agentExamples.id, c.req.param("exId")), eq(agentExamples.agentId, agent.id))).returning();
  if (!row) throw new HttpError(404, "Example not found");
  return c.json({ example: row });
});

agentsRoute.delete("/:id/examples/:exId", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  await db.delete(agentExamples).where(and(eq(agentExamples.id, c.req.param("exId")), eq(agentExamples.agentId, agent.id)));
  return c.json({ deleted: true });
});

/* ---------- Agent API keys (use the agent from your own apps) ---------- */

agentsRoute.get("/:id/api-keys", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const rows = await db.select({
    id: agentApiKeys.id, name: agentApiKeys.name, keyPrefix: agentApiKeys.keyPrefix, requestCount: agentApiKeys.requestCount,
    lastUsedAt: agentApiKeys.lastUsedAt, createdAt: agentApiKeys.createdAt, scopes: agentApiKeys.scopes,
    settings: agentApiKeys.settings, expiresAt: agentApiKeys.expiresAt,
  }).from(agentApiKeys).where(and(eq(agentApiKeys.agentId, agent.id), isNull(agentApiKeys.revokedAt))).orderBy(desc(agentApiKeys.createdAt));
  return c.json({ keys: rows });
});

export const keySettingsSchema = z.object({
  rateLimitPerMinute: z.number().int().min(1).max(600).optional(),
  dailyCap: z.number().int().min(1).max(100_000).optional(),
  maxTokens: z.number().int().min(16).max(8192).optional(),
  temperature: z.number().min(0).max(2).optional(),
  allowSystemPrompt: z.boolean().optional(),
  allowedOrigins: z.array(z.string().url().max(200)).max(20).optional(),
  webSearch: z.boolean().optional(),
});
export const keyBody = z.object({
  name: z.string().trim().min(1).max(60),
  scopes: z.array(z.enum(["chat", "knowledge:write", "resume:grade"])).min(1).default(["chat"]),
  settings: keySettingsSchema.default({}),
  expiresAt: z.iso.datetime().nullable().optional(),
});

export type KeyBody = z.infer<typeof keyBody>;

/** Creates an agent API key. Only a SHA-256 hash is stored; the full key is returned exactly once. */
export async function createAgentKey(db: AppEnv["Variables"]["db"], agent: { id: string; userId: string }, body: KeyBody) {
  const [{ n } = { n: 0 }] = await db.select({ n: sql<number>`count(*)::int` }).from(agentApiKeys)
    .where(and(eq(agentApiKeys.agentId, agent.id), isNull(agentApiKeys.revokedAt)));
  if (n >= 10) throw new HttpError(409, "An agent can have at most 10 active API keys. Revoke one first.");
  const secret = `nx_live_${randomToken(24)}`;
  const [row] = await db.insert(agentApiKeys).values({
    agentId: agent.id, userId: agent.userId, name: body.name, scopes: body.scopes, settings: body.settings,
    expiresAt: body.expiresAt ? new Date(body.expiresAt) : null,
    keyPrefix: secret.slice(0, 12), keyHash: await sha256Hex(secret),
  }).returning({ id: agentApiKeys.id, name: agentApiKeys.name, keyPrefix: agentApiKeys.keyPrefix, createdAt: agentApiKeys.createdAt });
  return { key: row!, secret };
}

agentsRoute.post("/:id/api-keys", zValidator("json", keyBody), async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  return c.json(await createAgentKey(db, agent, c.req.valid("json")), 201);
});

agentsRoute.patch("/:id/api-keys/:keyId", zValidator("json", keyBody.partial()), async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const body = c.req.valid("json");
  const [row] = await db.update(agentApiKeys).set({
    ...(body.name ? { name: body.name } : {}), ...(body.scopes ? { scopes: body.scopes } : {}), ...(body.settings ? { settings: body.settings } : {}),
    ...(body.expiresAt !== undefined ? { expiresAt: body.expiresAt ? new Date(body.expiresAt) : null } : {}),
  }).where(and(eq(agentApiKeys.id, c.req.param("keyId")), eq(agentApiKeys.agentId, agent.id), isNull(agentApiKeys.revokedAt))).returning({ id: agentApiKeys.id });
  if (!row) throw new HttpError(404, "API key not found");
  return c.json({ saved: true });
});

agentsRoute.delete("/:id/api-keys/:keyId", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  await db.update(agentApiKeys).set({ revokedAt: new Date() })
    .where(and(eq(agentApiKeys.id, c.req.param("keyId")), eq(agentApiKeys.agentId, agent.id)));
  return c.json({ revoked: true });
});
