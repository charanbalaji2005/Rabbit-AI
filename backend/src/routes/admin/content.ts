import { eq, sql, type SQL } from "drizzle-orm";
import { Hono } from "hono";
import { agentApiKeys, agents, conversations } from "../../db/schema";
import { type AdminEnv, auditAs, requireElevated } from "./guard";
import { iso, isUuid, num, paging } from "./util";

/** Content moderation. Metadata only: message text, knowledge and keys are never returned. */
export const adminContent = new Hono<AdminEnv>();

const search = (q: string, ...cols: SQL[]) => (q ? sql`(${sql.join(cols.map((col) => sql`${col} ilike ${`%${q}%`}`), sql` or `)})` : sql`true`);

adminContent.get("/agents", async (c) => {
  const db = c.get("db");
  const { page, pageSize, offset } = paging(c);
  const q = (c.req.query("q") ?? "").trim().slice(0, 100);
  const where = search(q, sql`a.name`, sql`u.email`, sql`a.model`);
  const [rows, total] = await Promise.all([
    db.execute(sql`
      select a.id, a.name, a.description, a.provider, a.model, a.user_id, u.email, a.learning_enabled, a.created_at, a.updated_at,
        (select count(*) from knowledge_sources k where k.agent_id = a.id)::int as knowledge_sources,
        (select count(*) from agent_memories m where m.agent_id = a.id)::int as memories,
        (select count(*) from agent_examples e where e.agent_id = a.id)::int as examples,
        (select count(*) from agent_api_keys k where k.agent_id = a.id and k.revoked_at is null)::int as api_keys
      from agents a join "user" u on u.id = a.user_id where ${where}
      order by a.updated_at desc limit ${pageSize} offset ${offset}`),
    db.execute(sql`select count(*)::int as n from agents a join "user" u on u.id = a.user_id where ${where}`),
  ]);
  return c.json({
    agents: rows.rows.map((r) => ({
      id: r.id, name: r.name, description: String(r.description ?? "").slice(0, 300), provider: r.provider, model: r.model, ownerId: r.user_id, ownerEmail: r.email,
      learningEnabled: r.learning_enabled, createdAt: iso(r.created_at), updatedAt: iso(r.updated_at),
      knowledgeSources: num(r.knowledge_sources), memories: num(r.memories), examples: num(r.examples), apiKeys: num(r.api_keys),
    })),
    total: num(total.rows[0]?.n), page, pageSize,
  });
});

adminContent.post("/agents/:id/delete", requireElevated, async (c) => {
  const id = c.req.param("id");
  if (!isUuid(id)) return c.json({ error: "Agent not found." }, 404);
  const [a] = await c.get("db").delete(agents).where(eq(agents.id, id)).returning({ name: agents.name, userId: agents.userId });
  if (!a) return c.json({ error: "Agent not found." }, 404);
  await auditAs(c, "agent.deleted", "agent", id, { name: a.name, ownerId: a.userId });
  return c.json({ ok: true });
});

adminContent.get("/api-keys", async (c) => {
  const db = c.get("db");
  const { page, pageSize, offset } = paging(c);
  const status = c.req.query("status") ?? "active";
  const where = status === "revoked" ? sql`k.revoked_at is not null` : status === "all" ? sql`true` : sql`k.revoked_at is null`;
  const [rows, total] = await Promise.all([
    db.execute(sql`
      select k.id, k.name, k.key_prefix, k.agent_id, a.name as agent_name, u.email, k.scopes, k.request_count, k.last_used_at, k.expires_at, k.revoked_at, k.created_at
      from agent_api_keys k join agents a on a.id = k.agent_id join "user" u on u.id = k.user_id
      where ${where} order by k.created_at desc limit ${pageSize} offset ${offset}`),
    db.execute(sql`select count(*)::int as n from agent_api_keys k where ${where}`),
  ]);
  return c.json({
    keys: rows.rows.map((r) => ({
      id: r.id, name: r.name, keyPrefix: r.key_prefix, agentId: r.agent_id, agentName: r.agent_name, ownerEmail: r.email, scopes: r.scopes ?? [],
      requestCount: num(r.request_count), lastUsedAt: iso(r.last_used_at), expiresAt: iso(r.expires_at), revokedAt: iso(r.revoked_at), createdAt: iso(r.created_at),
    })),
    total: num(total.rows[0]?.n), page, pageSize,
  });
});

adminContent.post("/api-keys/:id/revoke", async (c) => {
  const id = c.req.param("id");
  if (!isUuid(id)) return c.json({ error: "Key not found." }, 404);
  const [k] = await c.get("db").update(agentApiKeys).set({ revokedAt: new Date() }).where(eq(agentApiKeys.id, id))
    .returning({ name: agentApiKeys.name, prefix: agentApiKeys.keyPrefix });
  if (!k) return c.json({ error: "Key not found." }, 404);
  await auditAs(c, "api_key.revoked", "api_key", id, { name: k.name, prefix: k.prefix });
  return c.json({ ok: true });
});

adminContent.get("/conversations", async (c) => {
  const db = c.get("db");
  const { page, pageSize, offset } = paging(c);
  const q = (c.req.query("q") ?? "").trim().slice(0, 100);
  const shared = c.req.query("shared") === "true";
  const where = sql`${search(q, sql`c.title`, sql`u.email`, sql`c.model`)} and ${shared ? sql`c.share_token is not null` : sql`true`}`;
  const [rows, total] = await Promise.all([
    db.execute(sql`
      select c.id, c.title, u.email, c.provider, c.model, c.share_token is not null as shared, c.locked, c.created_at, c.updated_at,
        (select count(*) from messages m where m.conversation_id = c.id)::int as message_count
      from conversations c join "user" u on u.id = c.user_id where ${where}
      order by c.updated_at desc limit ${pageSize} offset ${offset}`),
    db.execute(sql`select count(*)::int as n from conversations c join "user" u on u.id = c.user_id where ${where}`),
  ]);
  return c.json({
    conversations: rows.rows.map((r) => ({
      // Locked chats are private even from admins: their titles are hidden.
      id: r.id, title: r.locked ? "Locked chat" : r.title, ownerEmail: r.email, provider: r.provider, model: r.model, messageCount: num(r.message_count),
      shared: r.shared, locked: r.locked, createdAt: iso(r.created_at), updatedAt: iso(r.updated_at),
    })),
    total: num(total.rows[0]?.n), page, pageSize,
  });
});

adminContent.post("/conversations/:id/unshare", async (c) => {
  const id = c.req.param("id");
  if (!isUuid(id)) return c.json({ error: "Conversation not found." }, 404);
  const [r] = await c.get("db").update(conversations).set({ shareToken: null, sharedAt: null }).where(eq(conversations.id, id)).returning({ id: conversations.id });
  if (!r) return c.json({ error: "Conversation not found." }, 404);
  await auditAs(c, "conversation.unshared", "conversation", id);
  return c.json({ ok: true });
});

adminContent.post("/conversations/:id/delete", requireElevated, async (c) => {
  const id = c.req.param("id");
  if (!isUuid(id)) return c.json({ error: "Conversation not found." }, 404);
  const [r] = await c.get("db").delete(conversations).where(eq(conversations.id, id)).returning({ userId: conversations.userId });
  if (!r) return c.json({ error: "Conversation not found." }, 404);
  await auditAs(c, "conversation.deleted", "conversation", id, { ownerId: r.userId });
  return c.json({ ok: true });
});

adminContent.get("/finetune-jobs", async (c) => {
  const db = c.get("db");
  const { page, pageSize, offset } = paging(c);
  const [rows, total] = await Promise.all([
    db.execute(sql`
      select j.id, a.name as agent_name, u.email, j.provider, j.base_model, j.status, j.fine_tuned_model, j.error, j.example_count, j.created_at
      from finetune_jobs j join agents a on a.id = j.agent_id join "user" u on u.id = j.user_id
      order by j.created_at desc limit ${pageSize} offset ${offset}`),
    db.execute(sql`select count(*)::int as n from finetune_jobs`),
  ]);
  return c.json({
    jobs: rows.rows.map((r) => ({
      id: r.id, agentName: r.agent_name, ownerEmail: r.email, provider: r.provider, baseModel: r.base_model, status: r.status,
      fineTunedModel: r.fine_tuned_model ?? null, error: r.error ? String(r.error).slice(0, 300) : null, exampleCount: num(r.example_count), createdAt: iso(r.created_at),
    })),
    total: num(total.rows[0]?.n), page, pageSize,
  });
});
