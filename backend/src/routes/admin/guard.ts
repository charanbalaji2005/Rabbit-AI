import { and, eq, isNull, sql } from "drizzle-orm";
import type { Context } from "hono";
import { createMiddleware } from "hono/factory";
import type { DB } from "../../db/client";
import { adminAuditLog, adminLoginAttempts, adminSessions, user } from "../../db/schema";
import type { AppEnv } from "../../env";
import { clientIp } from "../../lib/admin-security";
import { randomToken, sha256Hex } from "../../lib/crypto";

export interface AdminUser {
  id: string;
  name: string;
  email: string;
  role: "admin" | "owner";
}

export interface AdminSessionInfo {
  id: string;
  createdAt: Date;
  expiresAt: Date;
  elevatedUntil: Date | null;
  ip: string | null;
}

export type AdminEnv = {
  Bindings: AppEnv["Bindings"];
  Variables: AppEnv["Variables"] & { admin: AdminUser; adminSession: AdminSessionInfo };
};

export const IDLE_MS = 30 * 60_000;
export const ABSOLUTE_MS = 12 * 3600_000;
export const ELEVATION_MS = 10 * 60_000;
const MAX_SESSIONS = 5;

/** Routes reachable without an admin session. */
const PUBLIC = /\/auth\/(login|verify|setup)$/;

export const isAdminRole = (r: string | null | undefined): r is "admin" | "owner" => r === "admin" || r === "owner";

const uaOf = (c: Context) => (c.req.header("user-agent") ?? "").slice(0, 300);
export const uaHash = (ua: string) => sha256Hex(`ua:${ua}`);

/** Validates the admin bearer token: not revoked, not expired, not idle, same device, still an admin. */
export const requireAdmin = createMiddleware<AdminEnv>(async (c, next) => {
  if (PUBLIC.test(c.req.path)) return next();
  const token = c.req.header("authorization")?.replace(/^Bearer\s+/i, "").trim();
  if (!token?.startsWith("adm_")) return c.json({ error: "Sign in to the admin panel." }, 401);
  const db = c.get("db");
  const [row] = await db.select({ s: adminSessions, u: user }).from(adminSessions)
    .innerJoin(user, eq(user.id, adminSessions.userId))
    .where(and(eq(adminSessions.tokenHash, await sha256Hex(token)), isNull(adminSessions.revokedAt))).limit(1);
  const now = Date.now();
  const expired = !row || row.s.expiresAt.getTime() < now || row.s.lastSeenAt.getTime() < now - IDLE_MS;
  if (expired) return c.json({ error: "Your admin session has expired. Sign in again." }, 401);
  if (row.s.uaHash !== (await uaHash(uaOf(c)))) {
    await db.update(adminSessions).set({ revokedAt: new Date() }).where(eq(adminSessions.id, row.s.id));
    await audit(c.get("db"), c, { adminId: row.u.id, adminEmail: row.u.email }, "admin.session.device_mismatch", "admin_session", row.s.id);
    return c.json({ error: "This session was started on another device. Sign in again." }, 401);
  }
  if (!isAdminRole(row.u.role) || row.u.banned) {
    await db.update(adminSessions).set({ revokedAt: new Date() }).where(eq(adminSessions.id, row.s.id));
    return c.json({ error: "Admin access was removed from this account." }, 403);
  }
  if (now - row.s.lastSeenAt.getTime() > 60_000) {
    await db.update(adminSessions).set({ lastSeenAt: new Date() }).where(eq(adminSessions.id, row.s.id));
  }
  c.set("admin", { id: row.u.id, name: row.u.name, email: row.u.email, role: row.u.role });
  c.set("adminSession", { id: row.s.id, createdAt: row.s.createdAt, expiresAt: row.s.expiresAt, elevatedUntil: row.s.elevatedUntil, ip: row.s.ip });
  await next();
});

export const requireOwner = createMiddleware<AdminEnv>(async (c, next) => {
  if (c.get("admin").role !== "owner") return c.json({ error: "Only an owner can do this.", code: "owner_required" }, 403);
  await next();
});

/** Step-up: the admin must have confirmed a fresh TOTP code within the last 10 minutes. */
export const requireElevated = createMiddleware<AdminEnv>(async (c, next) => {
  const until = c.get("adminSession").elevatedUntil;
  if (!until || until.getTime() < Date.now()) {
    return c.json({ error: "Confirm a code from your authenticator app to continue.", code: "elevation_required" }, 403);
  }
  await next();
});

export async function createAdminSession(db: DB, c: Context, userId: string): Promise<{ token: string; expiresAt: Date }> {
  const token = `adm_${randomToken(32)}`;
  const expiresAt = new Date(Date.now() + ABSOLUTE_MS);
  const ua = uaOf(c);
  await db.insert(adminSessions).values({
    userId, tokenHash: await sha256Hex(token), ip: clientIp(c.req.raw.headers), userAgent: ua, uaHash: await uaHash(ua), expiresAt,
  });
  // Keep at most MAX_SESSIONS live sessions per admin; revoke the oldest.
  await db.execute(sql`
    update admin_sessions set revoked_at = now()
    where user_id = ${userId} and revoked_at is null and id not in (
      select id from admin_sessions where user_id = ${userId} and revoked_at is null order by created_at desc limit ${MAX_SESSIONS})`);
  return { token, expiresAt };
}

/** Appends to the audit log. Never throws: auditing must not break the action, but failures are logged. */
export async function audit(
  db: DB,
  c: Context,
  who: { adminId?: string | null; adminEmail?: string | null },
  action: string,
  targetType?: string | null,
  targetId?: string | null,
  details: Record<string, unknown> = {},
) {
  try {
    await db.insert(adminAuditLog).values({
      adminId: who.adminId ?? null, adminEmail: who.adminEmail ?? null, action, targetType: targetType ?? null, targetId: targetId ?? null,
      details, ip: clientIp(c.req.raw.headers), userAgent: uaOf(c),
    });
  } catch (e) {
    console.error("audit failed", action, e instanceof Error ? e.message : e);
  }
}

/** Audit as the signed-in admin. */
export const auditAs = (c: Context<AdminEnv>, action: string, targetType?: string, targetId?: string, details?: Record<string, unknown>) =>
  audit(c.get("db"), c, { adminId: c.get("admin").id, adminEmail: c.get("admin").email }, action, targetType, targetId, details);

/* ---------- lockout: 5 failures in 15 minutes locks the key for 15 minutes ---------- */

const WINDOW_MS = 15 * 60_000;
const MAX_FAILURES = 5;

export async function lockedFor(db: DB, rawKey: string): Promise<number> {
  const [row] = await db.select().from(adminLoginAttempts).where(eq(adminLoginAttempts.key, await sha256Hex(rawKey))).limit(1);
  const ms = row?.lockedUntil ? row.lockedUntil.getTime() - Date.now() : 0;
  return ms > 0 ? ms : 0;
}

export async function recordFailure(db: DB, rawKey: string) {
  const key = await sha256Hex(rawKey);
  const [row] = await db.select().from(adminLoginAttempts).where(eq(adminLoginAttempts.key, key)).limit(1);
  const fresh = !row || row.windowStart.getTime() < Date.now() - WINDOW_MS;
  const failures = fresh ? 1 : row.failures + 1;
  const values = {
    failures,
    windowStart: fresh ? new Date() : row.windowStart,
    lockedUntil: failures >= MAX_FAILURES ? new Date(Date.now() + WINDOW_MS) : (row?.lockedUntil ?? null),
  };
  await db.insert(adminLoginAttempts).values({ key, ...values }).onConflictDoUpdate({ target: adminLoginAttempts.key, set: values });
}

export async function clearFailures(db: DB, rawKey: string) {
  await db.delete(adminLoginAttempts).where(eq(adminLoginAttempts.key, await sha256Hex(rawKey)));
}

export const lockedMessage = (ms: number) => `Too many attempts. Try again in ${Math.ceil(ms / 60_000)} minute${ms > 60_000 ? "s" : ""}.`;
