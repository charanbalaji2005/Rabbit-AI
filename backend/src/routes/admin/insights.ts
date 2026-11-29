import { zValidator } from "@hono/zod-validator";
import { sql, type SQL } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { DEFAULT_SETTINGS, freeDailyLimit, getSettings, saveSettings } from "../../services/settings";
import { type AdminEnv, auditAs, requireElevated, requireOwner } from "./guard";
import { fillDays, iso, num, paging } from "./util";

export const adminInsights = new Hono<AdminEnv>();

adminInsights.get("/stats", async (c) => {
  const db = c.get("db");
  const [totals, signups, messages, byProvider, byStatus, freeToday, topUsers, limit, signIn] = await Promise.all([
    db.execute(sql`select
      (select count(*) from "user")::int as users,
      (select count(*) from "user" where created_at > now() - interval '7 days')::int as users7d,
      (select count(*) from "user" where created_at > now() - interval '30 days')::int as users30d,
      (select count(*) from "user" where banned)::int as banned_users,
      (select count(*) from "user" where role in ('admin', 'owner'))::int as admins,
      (select count(*) from conversations)::int as conversations,
      (select count(*) from messages)::int as messages,
      (select count(*) from messages where created_at > now() - interval '24 hours')::int as messages24h,
      (select count(*) from agents)::int as agents,
      (select count(*) from knowledge_sources)::int as knowledge_sources,
      (select count(*) from agent_memories)::int + (select count(*) from user_memories)::int as memories,
      (select count(*) from agent_api_keys where revoked_at is null)::int as api_keys_active,
      (select count(*) from finetune_jobs)::int as finetune_jobs,
      (select count(*) from resume_grades)::int as resume_grades,
      (select count(*) from attachments)::int as attachments`),
    db.execute(sql`select date_trunc('day', created_at)::date as day, count(*)::int as count from "user"
      where created_at > now() - interval '30 days' group by 1`),
    db.execute(sql`select date_trunc('day', created_at)::date as day, count(*)::int as count from messages
      where created_at > now() - interval '30 days' and role = 'user' group by 1`),
    db.execute(sql`select provider, count(*)::int as count, count(*) filter (where status <> 'ok' and status <> 'complete')::int as errors,
      coalesce(avg(duration_ms), 0)::int as avg_ms from usage_logs where created_at > now() - interval '30 days' group by provider order by 2 desc limit 20`),
    db.execute(sql`select status, count(*)::int as count from usage_logs where created_at > now() - interval '30 days' group by status order by 2 desc`),
    db.execute(sql`select coalesce(sum(count), 0)::int as messages, count(*)::int as users from free_usage where day = current_date`),
    db.execute(sql`select u.id, u.name, u.email, count(m.id)::int as messages from messages m join "user" u on u.id = m.user_id
      where m.created_at > now() - interval '30 days' and m.role = 'user' group by u.id order by 4 desc limit 8`),
    freeDailyLimit(db, c.env),
    // credential = email + password; google / github = social sign-in (app, website or CLI).
    db.execute(sql`select provider_id, count(distinct user_id)::int as users from account group by 1 order by 2 desc`),
  ]);
  const t = totals.rows[0] ?? {};
  return c.json({
    totals: {
      users: num(t.users), users7d: num(t.users7d), users30d: num(t.users30d), bannedUsers: num(t.banned_users), admins: num(t.admins),
      conversations: num(t.conversations), messages: num(t.messages), messages24h: num(t.messages24h), agents: num(t.agents),
      knowledgeSources: num(t.knowledge_sources), memories: num(t.memories), apiKeysActive: num(t.api_keys_active), finetuneJobs: num(t.finetune_jobs),
      resumeGrades: num(t.resume_grades), attachments: num(t.attachments),
    },
    signups: fillDays(signups.rows, 30, (day, r) => ({ day, count: num(r?.count) })),
    messages: fillDays(messages.rows, 30, (day, r) => ({ day, count: num(r?.count) })),
    usage: {
      byProvider: byProvider.rows.map((r) => ({ provider: r.provider, count: num(r.count), errors: num(r.errors), avgMs: num(r.avg_ms) })),
      byStatus: byStatus.rows.map((r) => ({ status: r.status, count: num(r.count) })),
    },
    freeTier: { todayMessages: num(freeToday.rows[0]?.messages), todayUsers: num(freeToday.rows[0]?.users), dailyLimit: limit },
    topUsers: topUsers.rows.map((r) => ({ id: r.id, name: r.name, email: r.email, messages: num(r.messages) })),
    signInMethods: signIn.rows.map((r) => ({ provider: r.provider_id, users: num(r.users) })),
  });
});

adminInsights.get("/usage", async (c) => {
  const db = c.get("db");
  const days = [7, 30, 90].includes(Number(c.req.query("days"))) ? Number(c.req.query("days")) : 30;
  const since = sql`created_at > now() - make_interval(days => ${days})`;
  const err = sql`status <> 'ok' and status <> 'complete'`;
  const [sum, byDay, byProvider, byModel, bySource] = await Promise.all([
    db.execute(sql`select count(*)::int as total, count(*) filter (where ${err})::int as errors, coalesce(avg(duration_ms), 0)::int as avg_ms from usage_logs where ${since}`),
    db.execute(sql`select date_trunc('day', created_at)::date as day, count(*)::int as count, count(*) filter (where ${err})::int as errors from usage_logs where ${since} group by 1`),
    db.execute(sql`select provider, count(*)::int as count, count(*) filter (where ${err})::int as errors, coalesce(avg(duration_ms), 0)::int as avg_ms
      from usage_logs where ${since} group by provider order by 2 desc`),
    db.execute(sql`select provider, model, count(*)::int as count from usage_logs where ${since} group by provider, model order by 3 desc limit 20`),
    db.execute(sql`select source, count(*)::int as count from usage_logs where ${since} group by source order by 2 desc`),
  ]);
  const s = sum.rows[0] ?? {};
  return c.json({
    days, total: num(s.total), errors: num(s.errors), avgMs: num(s.avg_ms),
    byDay: fillDays(byDay.rows, days, (day, r) => ({ day, count: num(r?.count), errors: num(r?.errors) })),
    byProvider: byProvider.rows.map((r) => ({ provider: r.provider, count: num(r.count), errors: num(r.errors), avgMs: num(r.avg_ms) })),
    byModel: byModel.rows.map((r) => ({ provider: r.provider, model: r.model, count: num(r.count) })),
    bySource: bySource.rows.map((r) => ({ source: r.source, count: num(r.count) })),
  });
});

adminInsights.get("/settings", async (c) => {
  return c.json({ settings: await getSettings(c.get("db")), defaults: { freeDailyMessages: Number(c.env.FREE_DAILY_MESSAGES ?? 50) } });
});

const settingsBody = z.object({
  maintenanceMode: z.boolean().optional(),
  maintenanceMessage: z.string().trim().min(1).max(500).optional(),
  registrationOpen: z.boolean().optional(),
  freeDailyMessages: z.number().int().min(0).max(100_000).nullable().optional(),
}).strict();

adminInsights.put("/settings", requireOwner, requireElevated, zValidator("json", settingsBody), async (c) => {
  const db = c.get("db");
  const patch = c.req.valid("json");
  const before = await getSettings(db);
  const settings = await saveSettings(db, patch, c.get("admin").email);
  const changed = Object.fromEntries(Object.keys(patch).map((k) => [k, { from: before[k as keyof typeof before], to: settings[k as keyof typeof settings] }]));
  await auditAs(c, "settings.updated", "settings", undefined, changed);
  return c.json({ settings });
});

adminInsights.get("/system", (c) => {
  const e = c.env;
  const base = e.BETTER_AUTH_URL.replace(/\/+$/, "");
  return c.json({
    env: {
      appEnv: e.APP_ENV, freeTierGroq: Boolean(e.GROQ_API_KEY), freeGemini: Boolean(e.GEMINI_API_KEY), serverOpenAI: Boolean(e.OPENAI_API_KEY),
      workersAI: Boolean(e.AI), email: Boolean(e.RESEND_API_KEY), googleSignIn: Boolean(e.GOOGLE_CLIENT_ID && e.GOOGLE_CLIENT_SECRET),
      githubSignIn: Boolean(e.GITHUB_CLIENT_ID && e.GITHUB_CLIENT_SECRET),
      ipAllowlist: Boolean(e.ADMIN_IP_ALLOWLIST?.trim()),
    },
    // Groq powers the free tier and is the default AI in the app and the CLI.
    defaultAI: e.GROQ_API_KEY ? { provider: "Groq", model: e.GROQ_DEFAULT_MODEL?.trim() || "llama-3.3-70b-versatile" } : null,
    auth: {
      cliLoginUrl: `${base}/cli/login`,
      googleCallback: `${base}/api/auth/callback/google`,
      githubCallback: `${base}/api/auth/callback/github`,
    },
    defaults: DEFAULT_SETTINGS,
    version: "1.1.0",
    serverTime: new Date().toISOString(),
  });
});

adminInsights.get("/audit", async (c) => {
  const db = c.get("db");
  const { page, pageSize, offset } = paging(c, 200);
  const action = (c.req.query("action") ?? "").trim().slice(0, 80);
  const q = (c.req.query("q") ?? "").trim().slice(0, 100);
  const conds: SQL[] = [sql`true`];
  if (action) conds.push(sql`action like ${`${action}%`}`);
  if (q) conds.push(sql`(admin_email ilike ${`%${q}%`} or target_id = ${q} or ip = ${q} or details::text ilike ${`%${q}%`})`);
  const where = sql.join(conds, sql` and `);
  const [rows, total] = await Promise.all([
    db.execute(sql`select * from admin_audit_log where ${where} order by created_at desc limit ${pageSize} offset ${offset}`),
    db.execute(sql`select count(*)::int as n from admin_audit_log where ${where}`),
  ]);
  return c.json({
    entries: rows.rows.map((r) => ({
      id: r.id, adminEmail: r.admin_email ?? null, action: r.action, targetType: r.target_type ?? null, targetId: r.target_id ?? null,
      details: r.details ?? {}, ip: r.ip ?? null, userAgent: r.user_agent ?? null, createdAt: iso(r.created_at),
    })),
    total: num(total.rows[0]?.n), page, pageSize,
  });
});
