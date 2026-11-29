import { zValidator } from "@hono/zod-validator";
import { and, desc, eq, ilike, lt, or, sql } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { agents, conversations, messages } from "../db/schema";
import type { AppEnv } from "../env";
import { HttpError } from "../lib/errors";
import { verifyUnlockToken } from "../services/chat-lock";
import { profiles } from "../db/schema";
import { randomToken } from "../lib/crypto";
import { createAgentKey, keyBody } from "./agents";

export const conversationsRoute = new Hono<AppEnv>();

const listQuery = z.object({
  q: z.string().max(200).optional(),
  archived: z.enum(["true", "false"]).optional(),
  locked: z.enum(["true", "false"]).optional(),
  before: z.iso.datetime().optional(),
  limit: z.coerce.number().int().min(1).max(100).default(30),
});

conversationsRoute.get("/", zValidator("query", listQuery), async (c) => {
  const db = c.get("db");
  const { q, archived, before, limit, locked } = c.req.valid("query");
  const userId = c.get("user").id;
  const wantLocked = locked === "true";
  if (wantLocked && !(await verifyUnlockToken(c.env.BETTER_AUTH_SECRET, userId, c.req.header("x-chat-unlock")))) {
    return c.json({ error: "Unlock to see locked chats.", locked: true }, 403);
  }
  const filters = [eq(conversations.userId, userId), eq(conversations.locked, wantLocked), ...(wantLocked ? [] : [eq(conversations.archived, archived === "true")])];
  if (before) filters.push(lt(conversations.updatedAt, new Date(before)));
  if (q?.trim()) {
    const pattern = `%${q.trim().replace(/[\\%_]/g, (m) => `\\${m}`)}%`;
    filters.push(or(
      ilike(conversations.title, pattern),
      sql`exists (select 1 from ${messages} m where m.conversation_id = ${conversations.id} and m.content ilike ${pattern})`,
    )!);
  }
  const rows = await db.select({
    id: conversations.id, title: conversations.title, provider: conversations.provider, model: conversations.model,
    pinned: conversations.pinned, archived: conversations.archived, updatedAt: conversations.updatedAt, locked: conversations.locked,
    agentId: conversations.agentId, agentName: agents.name, shared: sql<boolean>`${conversations.shareToken} is not null`,
  }).from(conversations).leftJoin(agents, eq(agents.id, conversations.agentId))
    .where(and(...filters)).orderBy(desc(conversations.pinned), desc(conversations.updatedAt)).limit(limit);
  const [lockedCount] = wantLocked ? [{ n: 0 }] : await c.get("db").select({ n: sql<number>`count(*)::int` }).from(conversations).where(and(eq(conversations.userId, userId), eq(conversations.locked, true)));
  return c.json({ conversations: rows, nextBefore: rows.length === limit ? rows.at(-1)!.updatedAt : null, lockedCount: lockedCount?.n ?? 0 });
});

const patchBody = z.object({
  title: z.string().trim().min(1).max(120).optional(),
  pinned: z.boolean().optional(),
  archived: z.boolean().optional(),
  locked: z.boolean().optional(),
});

conversationsRoute.patch("/:id", zValidator("json", patchBody), async (c) => {
  const db = c.get("db");
  const body = c.req.valid("json");
  const userId = c.get("user").id;
  if (body.locked === true) {
    const [p] = await db.select({ h: profiles.chatLockHash }).from(profiles).where(eq(profiles.userId, userId)).limit(1);
    if (!p?.h) throw new HttpError(409, "Set a chat lock PIN first.");
  }
  if (body.locked === false && !(await verifyUnlockToken(c.env.BETTER_AUTH_SECRET, userId, c.req.header("x-chat-unlock")))) {
    throw new HttpError(403, "Enter your PIN to unlock this chat.");
  }
  const [row] = await db.update(conversations).set({ ...body, ...(body.locked ? { shareToken: null, sharedAt: null } : {}) })
    .where(and(eq(conversations.id, c.req.param("id")), eq(conversations.userId, c.get("user").id))).returning();
  if (!row) throw new HttpError(404, "Conversation not found");
  return c.json({ conversation: row });
});

conversationsRoute.delete("/:id", async (c) => {
  const [row] = await c.get("db").delete(conversations)
    .where(and(eq(conversations.id, c.req.param("id")), eq(conversations.userId, c.get("user").id))).returning({ id: conversations.id });
  if (!row) throw new HttpError(404, "Conversation not found");
  return c.json({ deleted: true });
});

async function ownedConversation(db: AppEnv["Variables"]["db"], userId: string, id: string) {
  if (!/^[0-9a-f-]{36}$/i.test(id)) throw new HttpError(404, "Chat not found");
  const [row] = await db.select().from(conversations).where(and(eq(conversations.id, id), eq(conversations.userId, userId))).limit(1);
  if (!row) throw new HttpError(404, "Chat not found");
  return row;
}

const shareUrl = (base: string, token: string) => `${base.replace(/\/+$/, "")}/s/${token}`;

/** Read-only public link. Reuses the existing token so links already sent keep working. */
conversationsRoute.post("/:id/share", async (c) => {
  const db = c.get("db");
  const conv = await ownedConversation(db, c.get("user").id, c.req.param("id"));
  if (conv.locked) throw new HttpError(409, "Locked chats can't be shared. Unlock it first.");
  const token = conv.shareToken ?? randomToken(16);
  await db.update(conversations).set({ shareToken: token, sharedAt: conv.sharedAt ?? new Date() }).where(eq(conversations.id, conv.id));
  return c.json({ url: shareUrl(c.env.BETTER_AUTH_URL, token), sharedAt: conv.sharedAt ?? new Date() });
});

conversationsRoute.delete("/:id/share", async (c) => {
  const db = c.get("db");
  const conv = await ownedConversation(db, c.get("user").id, c.req.param("id"));
  await db.update(conversations).set({ shareToken: null, sharedAt: null }).where(eq(conversations.id, conv.id));
  return c.json({ shared: false });
});

/**
 * API key to use this chat's assistant from other apps (OpenAI-compatible /api/v1).
 * Keys belong to agents: a chat with an agent uses it; otherwise an agent is created with the
 * chat's model, and the chat is linked to it so later messages share its memories and learning.
 */
conversationsRoute.post("/:id/api-key", zValidator("json", keyBody.partial({ scopes: true, settings: true })), async (c) => {
  const db = c.get("db");
  const userId = c.get("user").id;
  const conv = await ownedConversation(db, userId, c.req.param("id"));
  if (["nexora-tool"].includes(conv.provider)) throw new HttpError(422, "This chat has no model to call. Send a normal message first.");
  let agent = conv.agentId ? (await db.select().from(agents).where(and(eq(agents.id, conv.agentId), eq(agents.userId, userId))).limit(1))[0] : undefined;
  let created = false;
  if (!agent) {
    [agent] = await db.insert(agents).values({
      userId, name: (conv.title || "Chat assistant").slice(0, 60), description: `Created from the chat “${conv.title}” for API access.`,
      provider: conv.provider, model: conv.model,
    }).returning();
    await db.update(conversations).set({ agentId: agent!.id }).where(eq(conversations.id, conv.id));
    created = true;
  }
  const body = c.req.valid("json");
  const out = await createAgentKey(db, agent!, { scopes: ["chat"], settings: {}, ...body });
  return c.json({ ...out, agent: { id: agent!.id, name: agent!.name }, createdAgent: created, baseUrl: `${c.env.BETTER_AUTH_URL.replace(/\/+$/, "")}/api/v1` }, 201);
});
