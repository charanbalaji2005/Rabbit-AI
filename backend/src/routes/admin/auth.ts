import { zValidator } from "@hono/zod-validator";
import { and, desc, eq, isNull, sql } from "drizzle-orm";
import { Hono, type Context } from "hono";
import { z } from "zod";
import { adminFactors, adminSessions, user } from "../../db/schema";
import {
  adminPasswordProblem, clientIp, hashAdminPassword, hashCode, newRecoveryCodes, newTotpSecret, otpauthUrl, readPending, safeEqual,
  signPending, verifyAdminPassword, verifyTotp,
} from "../../lib/admin-security";
import { decryptSecret, encryptSecret } from "../../lib/crypto";
import {
  type AdminEnv, ELEVATION_MS, audit, auditAs, clearFailures, createAdminSession, isAdminRole, lockedFor, lockedMessage, recordFailure, uaHash,
} from "./guard";

export const adminAuth = new Hono<AdminEnv>();

const totpAad = (uid: string) => `rabbit-admin-totp:v1:${uid}`;
const pendingSecret = (env: AdminEnv["Bindings"]) => `${env.BETTER_AUTH_SECRET}:${env.KEY_ENCRYPTION_SECRET}`;
const ua = (h: string | undefined) => uaHash((h ?? "").slice(0, 300));
const emailSchema = z.string().trim().toLowerCase().email().max(254);

async function findAdmin(db: AdminEnv["Variables"]["db"], email: string) {
  const [row] = await db.select({ u: user, f: adminFactors }).from(user)
    .leftJoin(adminFactors, eq(adminFactors.userId, user.id))
    .where(sql`lower(${user.email}) = ${email}`).limit(1);
  return row;
}

/**
 * Starts authenticator enrolment: stores the admin password hash and a fresh TOTP secret
 * (disabled until confirmed via /verify within 5 minutes) and signs out other admin sessions.
 */
async function startEnrolment(c: Context<AdminEnv>, userId: string, email: string, password: string) {
  const db = c.get("db");
  const secret = newTotpSecret();
  const { ciphertext, iv } = await encryptSecret(secret, c.env.KEY_ENCRYPTION_SECRET, totpAad(userId));
  const values = {
    passwordHash: await hashAdminPassword(password), setupCodeHash: null, setupExpiresAt: null,
    secretCiphertext: ciphertext, secretIv: iv, enabled: false, lastStep: 0, recoveryHashes: [] as string[], updatedAt: new Date(),
  };
  await db.insert(adminFactors).values({ userId, ...values }).onConflictDoUpdate({ target: adminFactors.userId, set: values });
  await db.update(adminSessions).set({ revokedAt: new Date() }).where(and(eq(adminSessions.userId, userId), isNull(adminSessions.revokedAt)));
  const pendingToken = await signPending({ uid: userId, stage: "enroll", ua: await ua(c.req.header("user-agent")) }, pendingSecret(c.env));
  return { stage: "enroll" as const, pendingToken, secret, otpauthUrl: otpauthUrl(secret, email) };
}

const ownerEmails = (env: AdminEnv["Bindings"]) =>
  (env.ADMIN_OWNER_EMAILS ?? "").split(",").map((s) => s.trim().toLowerCase()).filter(Boolean);

/** First-time setup with a single-use code: choose the admin password, then enrol TOTP. */
adminAuth.post("/setup", zValidator("json", z.object({ email: emailSchema, setupCode: z.string().max(40), password: z.string().max(200) })), async (c) => {
  const db = c.get("db");
  const { email, setupCode, password } = c.req.valid("json");
  const key = `setup:${email}:${clientIp(c.req.raw.headers)}`;
  const locked = await lockedFor(db, key);
  if (locked) return c.json({ error: lockedMessage(locked) }, 429);

  const row = await findAdmin(db, email);
  const codeOk = Boolean(row?.f?.setupCodeHash) && safeEqual(await hashCode(setupCode), row!.f!.setupCodeHash!);
  const valid = row && codeOk && row.f!.setupExpiresAt && row.f!.setupExpiresAt.getTime() > Date.now() && isAdminRole(row.u.role) && !row.u.banned;
  if (!valid) {
    await recordFailure(db, key);
    await audit(db, c, { adminEmail: email }, "admin.setup.failed");
    return c.json({ error: "That setup code is invalid or has expired. Ask for a new one." }, 401);
  }
  const problem = adminPasswordProblem(password, email);
  if (problem) return c.json({ error: problem }, 422);

  // The setup code is consumed here; TOTP must be confirmed within 5 minutes to finish.
  const enrol = await startEnrolment(c, row.u.id, row.u.email, password);
  await clearFailures(db, key);
  await audit(db, c, { adminId: row.u.id, adminEmail: row.u.email }, "admin.setup.started", "user", row.u.id);
  return c.json(enrol);
});

/** Step 1: admin password. Every failure looks the same and counts toward the lockout. */
adminAuth.post("/login", zValidator("json", z.object({ email: emailSchema, password: z.string().max(200) })), async (c) => {
  const db = c.get("db");
  const { email, password } = c.req.valid("json");
  const key = `login:${email}:${clientIp(c.req.raw.headers)}`;
  const locked = await lockedFor(db, key);
  if (locked) return c.json({ error: lockedMessage(locked) }, 429);

  const row = await findAdmin(db, email);

  // First sign-in without a setup code: an owner (ADMIN_OWNER_EMAILS, or already admin/owner) whose
  // admin access isn't set up yet may use ADMIN_DEFAULT_PASSWORD. It becomes their admin password and
  // they go straight to authenticator enrolment. Once enrolled, the default password stops being special.
  const defaultPassword = c.env.ADMIN_DEFAULT_PASSWORD;
  if (row && !row.f?.enabled && !row.u.banned && defaultPassword && safeEqual(password, defaultPassword)
    && (isAdminRole(row.u.role) || ownerEmails(c.env).includes(email))) {
    if (!isAdminRole(row.u.role)) await db.update(user).set({ role: "owner" }).where(eq(user.id, row.u.id));
    const enrol = await startEnrolment(c, row.u.id, row.u.email, password);
    await clearFailures(db, key);
    await audit(db, c, { adminId: row.u.id, adminEmail: row.u.email }, "admin.setup.started", "user", row.u.id, { via: "default_password" });
    return c.json(enrol);
  }

  const passwordOk = await verifyAdminPassword(password, row?.f?.passwordHash); // runs even when there's no row
  if (!row || !passwordOk || !isAdminRole(row.u.role) || row.u.banned || !row.f?.enabled) {
    await recordFailure(db, key);
    await audit(db, c, { adminId: row?.u.id, adminEmail: email }, "admin.login.failed", "user", row?.u.id ?? null,
      { reason: !row ? "unknown_email" : !passwordOk ? "bad_password" : !row.f?.enabled ? "setup_incomplete" : "not_admin" });
    return c.json({ error: "Invalid email or admin password." }, 401);
  }
  await clearFailures(db, key);
  const pendingToken = await signPending({ uid: row.u.id, stage: "totp", ua: await ua(c.req.header("user-agent")) }, pendingSecret(c.env));
  return c.json({ stage: "totp", pendingToken });
});

/** Step 2: TOTP (or a single-use recovery code). Finishes enrolment when coming from /setup. */
adminAuth.post("/verify", zValidator("json", z.object({ pendingToken: z.string().max(2000), code: z.string().max(40) })), async (c) => {
  const db = c.get("db");
  const { pendingToken, code } = c.req.valid("json");
  const p = await readPending(pendingToken, pendingSecret(c.env));
  if (!p || p.ua !== (await ua(c.req.header("user-agent")))) return c.json({ error: "Your sign-in took too long. Start again." }, 401);
  const key = `totp:${p.uid}`;
  const locked = await lockedFor(db, key);
  if (locked) return c.json({ error: lockedMessage(locked) }, 429);

  const [row] = await db.select({ u: user, f: adminFactors }).from(user).innerJoin(adminFactors, eq(adminFactors.userId, user.id)).where(eq(user.id, p.uid)).limit(1);
  if (!row || !isAdminRole(row.u.role) || row.u.banned || !row.f.secretCiphertext || !row.f.secretIv) {
    return c.json({ error: "Admin access isn't available for this account." }, 403);
  }
  if (p.stage === "totp" && !row.f.enabled) return c.json({ error: "Finish admin setup first." }, 403);
  // An enrolment token can only finish an enrolment that is still pending.
  if (p.stage === "enroll" && row.f.enabled) return c.json({ error: "Setup is already complete. Sign in instead." }, 409);
  const secret = await decryptSecret(row.f.secretCiphertext, row.f.secretIv, c.env.KEY_ENCRYPTION_SECRET, totpAad(row.u.id));
  const who = { adminId: row.u.id, adminEmail: row.u.email };

  let step = await verifyTotp(secret, code, row.f.lastStep);
  let usedRecovery = false;
  if (step === null && p.stage === "totp" && /^[a-z0-9]{4}-?[a-z0-9]{4}-?[a-z0-9]{4}$/i.test(code.trim())) {
    const h = await hashCode(code);
    if (row.f.recoveryHashes.includes(h)) {
      usedRecovery = true;
      await db.update(adminFactors).set({ recoveryHashes: row.f.recoveryHashes.filter((x) => x !== h), updatedAt: new Date() }).where(eq(adminFactors.userId, row.u.id));
    }
  }
  if (step === null && !usedRecovery) {
    await recordFailure(db, key);
    await audit(db, c, who, p.stage === "enroll" ? "admin.setup.code_failed" : "admin.login.code_failed", "user", row.u.id);
    return c.json({ error: "That code isn't valid. Check your authenticator app's time and try the newest code." }, 401);
  }
  await clearFailures(db, key);

  let recoveryCodes: string[] | undefined;
  if (p.stage === "enroll") {
    recoveryCodes = newRecoveryCodes();
    await db.update(adminFactors).set({
      enabled: true, lastStep: step ?? row.f.lastStep, recoveryHashes: await Promise.all(recoveryCodes.map(hashCode)), updatedAt: new Date(),
    }).where(eq(adminFactors.userId, row.u.id));
    await audit(db, c, who, "admin.setup.completed", "user", row.u.id);
  } else if (step !== null) {
    await db.update(adminFactors).set({ lastStep: step, updatedAt: new Date() }).where(eq(adminFactors.userId, row.u.id));
  }
  if (usedRecovery) await audit(db, c, who, "admin.recovery_code.used", "user", row.u.id, { remaining: row.f.recoveryHashes.length - 1 });

  const { token, expiresAt } = await createAdminSession(db, c, row.u.id);
  await audit(db, c, who, "admin.login", "user", row.u.id);
  return c.json({ token, expiresAt, admin: { id: row.u.id, name: row.u.name, email: row.u.email, role: row.u.role }, ...(recoveryCodes ? { recoveryCodes } : {}) });
});

/** Step-up: a fresh TOTP code unlocks sensitive actions for 10 minutes on this session. */
adminAuth.post("/elevate", zValidator("json", z.object({ code: z.string().max(10) })), async (c) => {
  const db = c.get("db");
  const admin = c.get("admin");
  const key = `elevate:${admin.id}`;
  const locked = await lockedFor(db, key);
  if (locked) return c.json({ error: lockedMessage(locked) }, 429);
  const [f] = await db.select().from(adminFactors).where(eq(adminFactors.userId, admin.id)).limit(1);
  if (!f?.secretCiphertext || !f.secretIv) return c.json({ error: "Admin setup is incomplete." }, 403);
  const secret = await decryptSecret(f.secretCiphertext, f.secretIv, c.env.KEY_ENCRYPTION_SECRET, totpAad(admin.id));
  const step = await verifyTotp(secret, c.req.valid("json").code, f.lastStep);
  if (step === null) {
    await recordFailure(db, key);
    await auditAs(c, "admin.elevate.failed");
    return c.json({ error: "That code isn't valid." }, 401);
  }
  await clearFailures(db, key);
  const elevatedUntil = new Date(Date.now() + ELEVATION_MS);
  await db.update(adminFactors).set({ lastStep: step }).where(eq(adminFactors.userId, admin.id));
  await db.update(adminSessions).set({ elevatedUntil }).where(eq(adminSessions.id, c.get("adminSession").id));
  await auditAs(c, "admin.elevate");
  return c.json({ elevatedUntil });
});

adminAuth.post("/logout", async (c) => {
  await c.get("db").update(adminSessions).set({ revokedAt: new Date() }).where(eq(adminSessions.id, c.get("adminSession").id));
  await auditAs(c, "admin.logout");
  return c.json({ ok: true });
});

adminAuth.get("/me", (c) => c.json({ admin: c.get("admin"), session: c.get("adminSession") }));

adminAuth.get("/sessions", async (c) => {
  const rows = await c.get("db").select().from(adminSessions)
    .where(and(eq(adminSessions.userId, c.get("admin").id), isNull(adminSessions.revokedAt), sql`${adminSessions.expiresAt} > now()`))
    .orderBy(desc(adminSessions.createdAt));
  const current = c.get("adminSession").id;
  return c.json({
    sessions: rows.map((s) => ({ id: s.id, ip: s.ip, userAgent: s.userAgent, createdAt: s.createdAt, lastSeenAt: s.lastSeenAt, expiresAt: s.expiresAt, current: s.id === current })),
  });
});

adminAuth.delete("/sessions/:id", async (c) => {
  const id = c.req.param("id");
  if (!/^[0-9a-f-]{36}$/i.test(id)) return c.json({ error: "Not found" }, 404);
  await c.get("db").update(adminSessions).set({ revokedAt: new Date() })
    .where(and(eq(adminSessions.id, id), eq(adminSessions.userId, c.get("admin").id)));
  await auditAs(c, "admin.session.revoked", "admin_session", id);
  return c.json({ ok: true });
});
