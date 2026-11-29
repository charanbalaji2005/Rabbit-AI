import { and, eq, isNull } from "drizzle-orm";
import type { DB } from "../db/client";
import { adminFactors, adminSessions } from "../db/schema";
import { hashCode, newSetupCode } from "../lib/admin-security";

export const SETUP_TTL_MS = 30 * 60_000;

/**
 * Issues a single-use admin setup code (shown once, stored only as a hash). It also resets the
 * admin password and TOTP and signs out every admin session, so the person sets everything up again.
 */
export async function issueSetupCode(db: DB, userId: string): Promise<{ setupCode: string; expiresAt: Date }> {
  const setupCode = newSetupCode();
  const expiresAt = new Date(Date.now() + SETUP_TTL_MS);
  const values = {
    setupCodeHash: await hashCode(setupCode), setupExpiresAt: expiresAt,
    passwordHash: null, secretCiphertext: null, secretIv: null, enabled: false, lastStep: 0, recoveryHashes: [] as string[], updatedAt: new Date(),
  };
  await db.insert(adminFactors).values({ userId, ...values }).onConflictDoUpdate({ target: adminFactors.userId, set: values });
  await db.update(adminSessions).set({ revokedAt: new Date() }).where(and(eq(adminSessions.userId, userId), isNull(adminSessions.revokedAt)));
  return { setupCode, expiresAt };
}

/** Removes every trace of admin access: credentials and sessions. */
export async function revokeAdminAccess(db: DB, userId: string) {
  await db.delete(adminFactors).where(eq(adminFactors.userId, userId));
  await db.update(adminSessions).set({ revokedAt: new Date() }).where(and(eq(adminSessions.userId, userId), isNull(adminSessions.revokedAt)));
}
