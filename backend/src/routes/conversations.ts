import { zValidator } from "@hono/zod-validator";
import { and, desc, eq, ilike, lt, or, sql } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { agents, conversations, messages } from "../db/schema";
import type { AppEnv } from "../env";
import { HttpError } from "../lib/errors";
import { verifyUnlockToken } from "../services/chat-lock";
import { profiles } from "../db/schema";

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
    agentId: conversations.agentId, agentName: agents.name,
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
