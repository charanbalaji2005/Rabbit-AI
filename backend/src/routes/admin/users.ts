import { zValidator } from "@hono/zod-validator";
import { and, eq, sql, type SQL } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { freeUsage, providerKeys, session, user } from "../../db/schema";
import { issueSetupCode, revokeAdminAccess } from "../../services/admin-setup";
import { type AdminEnv, auditAs, requireElevated, requireOwner } from "./guard";
import { iso, num, paging } from "./util";

export const adminUsers = new Hono<AdminEnv>();

const ID = /^[A-Za-z0-9_-]{1,64}$/;

function mapUser(r: Record<string, unknown>) {
  return {
    id: r.id, name: r.name, email: r.email, emailVerified: r.email_verified, role: r.role, banned: r.banned, banReason: r.ban_reason ?? null,
    createdAt: iso(r.created_at), lastActiveAt: iso(r.last_active_at), agents: num(r.agents), conversations: num(r.conversations), messages: num(r.messages),
  };
}

const userSelect = sql`
  select u.id, u.name, u.email, u.email_verified, u.role, u.banned, u.ban_reason, u.created_at,
    (select max(s.updated_at) from session s where s.user_id = u.id) as last_active_at,
    (select count(*) from agents a where a.user_id = u.id)::int as agents,
    (select count(*) from conversations c where c.user_id = u.id)::int as conversations,
    (select count(*) from messages m where m.user_id = u.id)::int as messages
  from "user" u`;

adminUsers.get("/", async (c) => {
  const db = c.get("db");
  const { page, pageSize, offset } = paging(c);
  const q = (c.req.query("q") ?? "").trim().slice(0, 100);
  const filter = c.req.query("filter") ?? "all";
  const conds: SQL[] = [sql`true`];
  if (q) conds.push(sql`(u.email ilike ${`%${q}%`} or u.name ilike ${`%${q}%`} or u.id = ${q})`);
  if (filter === "banned") conds.push(sql`u.banned`);
  if (filter === "admins") conds.push(sql`u.role in ('admin', 'owner')`);
  if (filter === "unverified") conds.push(sql`not u.email_verified`);
  const where = sql.join(conds, sql` and `);
  const [rows, total] = await Promise.all([
    db.execute(sql`${userSelect} where ${where} order by u.created_at desc limit ${pageSize} offset ${offset}`),
    db.execute(sql`select count(*)::int as n from "user" u where ${where}`),
  ]);
  return c.json({ users: rows.rows.map(mapUser), total: num(total.rows[0]?.n), page, pageSize });
});

async function loadUser(db: AdminEnv["Variables"]["db"], id: string) {
  if (!ID.test(id)) return null;
  const [u] = await db.select().from(user).where(eq(user.id, id)).limit(1);
  return u ?? null;
}

adminUsers.get("/:id", async (c) => {
  const db = c.get("db");
  const id = c.req.param("id");
  if (!ID.test(id)) return c.json({ error: "User not found." }, 404);
  const [rows, profile, keys, sessions, accounts, usage, byProvider, free] = await Promise.all([
    db.execute(sql`${userSelect} where u.id = ${id}`),
    db.execute(sql`select country, website, linkedin, languages, memory_enabled, chat_lock_hash is not null as chat_lock from profiles where user_id = ${id}`),
    db.select({ provider: providerKeys.provider, keyHint: providerKeys.keyHint, enabled: providerKeys.enabled, createdAt: providerKeys.createdAt }).from(providerKeys).where(eq(providerKeys.userId, id)),
    db.select({ id: session.id, ipAddress: session.ipAddress, userAgent: session.userAgent, createdAt: session.createdAt, expiresAt: session.expiresAt }).from(session)
      .where(and(eq(session.userId, id), sql`${session.expiresAt} > now()`)).orderBy(sql`${session.createdAt} desc`).limit(50),
    db.execute(sql`select provider_id, created_at from account where user_id = ${id}`),
    db.execute(sql`select count(*)::int as n from usage_logs where user_id = ${id} and created_at > now() - interval '30 days'`),
    db.execute(sql`select provider, count(*)::int as count from usage_logs where user_id = ${id} and created_at > now() - interval '30 days' group by provider order by 2 desc`),
    db.select({ count: freeUsage.count }).from(freeUsage).where(and(eq(freeUsage.userId, id), sql`${freeUsage.day} = current_date`)),
  ]);
  if (!rows.rows[0]) return c.json({ error: "User not found." }, 404);
  const p = profile.rows[0];
  return c.json({
    user: mapUser(rows.rows[0]),
    profile: p ? { country: p.country ?? null, website: p.website ?? null, linkedin: p.linkedin ?? null, languages: p.languages ?? [], memoryEnabled: p.memory_enabled, chatLockEnabled: p.chat_lock } : null,
    providerKeys: keys,
    sessions,
    accounts: accounts.rows.map((a) => ({ providerId: a.provider_id, createdAt: iso(a.created_at) })),
    usage: { last30d: num(usage.rows[0]?.n), byProvider: byProvider.rows.map((r) => ({ provider: r.provider, count: num(r.count) })) },
    freeToday: free[0]?.count ?? 0,
  });
});

adminUsers.post("/:id/ban", zValidator("json", z.object({ reason: z.string().trim().min(1).max(500) })), async (c) => {
  const target = await loadUser(c.get("db"), c.req.param("id"));
  if (!target) return c.json({ error: "User not found." }, 404);
  if (target.id === c.get("admin").id) return c.json({ error: "You can't ban yourself." }, 409);
  if (target.role === "owner" && c.get("admin").role !== "owner") return c.json({ error: "Only an owner can ban an owner.", code: "owner_required" }, 403);
  const db = c.get("db");
  const { reason } = c.req.valid("json");
  await db.update(user).set({ banned: true, banReason: reason, bannedAt: new Date() }).where(eq(user.id, target.id));
  await db.delete(session).where(eq(session.userId, target.id)); // sign them out everywhere
  await revokeAdminAccess(db, target.id);
  await auditAs(c, "user.ban", "user", target.id, { email: target.email, reason });
  return c.json({ ok: true });
});

adminUsers.post("/:id/unban", async (c) => {
  const target = await loadUser(c.get("db"), c.req.param("id"));
  if (!target) return c.json({ error: "User not found." }, 404);
  await c.get("db").update(user).set({ banned: false, banReason: null, bannedAt: null }).where(eq(user.id, target.id));
  await auditAs(c, "user.unban", "user", target.id, { email: target.email });
  return c.json({ ok: true });
});

adminUsers.post("/:id/revoke-sessions", async (c) => {
  const target = await loadUser(c.get("db"), c.req.param("id"));
  if (!target) return c.json({ error: "User not found." }, 404);
  await c.get("db").delete(session).where(eq(session.userId, target.id));
  await auditAs(c, "user.sessions.revoked", "user", target.id, { email: target.email });
  return c.json({ ok: true });
});

adminUsers.post("/:id/reset-free-usage", async (c) => {
  const target = await loadUser(c.get("db"), c.req.param("id"));
  if (!target) return c.json({ error: "User not found." }, 404);
  await c.get("db").delete(freeUsage).where(and(eq(freeUsage.userId, target.id), sql`${freeUsage.day} = current_date`));
  await auditAs(c, "user.free_usage.reset", "user", target.id, { email: target.email });
  return c.json({ ok: true });
});

adminUsers.post("/:id/verify-email", async (c) => {
  const target = await loadUser(c.get("db"), c.req.param("id"));
  if (!target) return c.json({ error: "User not found." }, 404);
  await c.get("db").update(user).set({ emailVerified: true }).where(eq(user.id, target.id));
  await auditAs(c, "user.email.verified", "user", target.id, { email: target.email });
  return c.json({ ok: true });
});

adminUsers.post("/:id/provider-keys/:provider/toggle", zValidator("json", z.object({ enabled: z.boolean() })), async (c) => {
  const target = await loadUser(c.get("db"), c.req.param("id"));
  if (!target) return c.json({ error: "User not found." }, 404);
  const provider = c.req.param("provider").slice(0, 40);
  const { enabled } = c.req.valid("json");
  await c.get("db").update(providerKeys).set({ enabled, updatedAt: new Date() }).where(and(eq(providerKeys.userId, target.id), eq(providerKeys.provider, provider)));
  await auditAs(c, enabled ? "user.provider_key.enabled" : "user.provider_key.disabled", "user", target.id, { email: target.email, provider });
  return c.json({ ok: true });
});

async function ownerCount(db: AdminEnv["Variables"]["db"]) {
  const r = await db.execute(sql`select count(*)::int as n from "user" where role = 'owner' and not banned`);
  return num(r.rows[0]?.n);
}

adminUsers.patch("/:id/role", requireOwner, requireElevated, zValidator("json", z.object({ role: z.enum(["user", "admin", "owner"]) })), async (c) => {
  const db = c.get("db");
  const target = await loadUser(c.get("db"), c.req.param("id"));
  if (!target) return c.json({ error: "User not found." }, 404);
  const { role } = c.req.valid("json");
  if (target.id === c.get("admin").id) return c.json({ error: "You can't change your own role." }, 409);
  if (target.banned && role !== "user") return c.json({ error: "Unban this user before giving them admin access." }, 409);
  if (target.role === "owner" && role !== "owner" && (await ownerCount(db)) <= 1) return c.json({ error: "There must always be at least one owner." }, 409);
  await db.update(user).set({ role }).where(eq(user.id, target.id));
  if (role === "user") await revokeAdminAccess(db, target.id);
  await auditAs(c, "user.role.changed", "user", target.id, { email: target.email, from: target.role, to: role });
  return c.json({ ok: true });
});

adminUsers.post("/:id/admin-setup-code", requireOwner, requireElevated, async (c) => {
  const target = await loadUser(c.get("db"), c.req.param("id"));
  if (!target) return c.json({ error: "User not found." }, 404);
  if (target.role !== "admin" && target.role !== "owner") return c.json({ error: "Give this user the admin role first." }, 409);
  if (target.banned) return c.json({ error: "This user is banned." }, 409);
  const out = await issueSetupCode(c.get("db"), target.id);
  await auditAs(c, "admin.setup_code.issued", "user", target.id, { email: target.email });
  return c.json(out);
});

adminUsers.post("/:id/delete", requireElevated, zValidator("json", z.object({ confirmEmail: z.string().trim().toLowerCase() })), async (c) => {
  const db = c.get("db");
  const target = await loadUser(c.get("db"), c.req.param("id"));
  if (!target) return c.json({ error: "User not found." }, 404);
  if (target.id === c.get("admin").id) return c.json({ error: "You can't delete your own account here." }, 409);
  if (c.req.valid("json").confirmEmail !== target.email.toLowerCase()) return c.json({ error: "The email you typed doesn't match." }, 422);
  if (target.role === "owner") {
    if (c.get("admin").role !== "owner") return c.json({ error: "Only an owner can delete an owner.", code: "owner_required" }, 403);
    if ((await ownerCount(db)) <= 1) return c.json({ error: "There must always be at least one owner." }, 409);
  }
  await db.delete(user).where(eq(user.id, target.id)); // cascades to all of their data
  await auditAs(c, "user.deleted", "user", target.id, { email: target.email, name: target.name });
  return c.json({ ok: true });
});
