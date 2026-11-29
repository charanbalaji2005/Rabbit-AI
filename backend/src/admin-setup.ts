/**
 * Issues a single-use admin setup code from the server (the root of trust for admin access).
 *
 *   npm run admin:setup -- you@example.com            # must be in ADMIN_OWNER_EMAILS, or already admin/owner
 *   npm run admin:setup -- you@example.com --owner    # promote to owner explicitly
 *
 * The person then opens the admin app → "Set up admin access", enters the code, chooses an admin
 * password and enrols an authenticator app. Needs DATABASE_URL for the PRIMARY (writable) database.
 */
import { neon } from "@neondatabase/serverless";
import { eq, sql } from "drizzle-orm";
import { drizzle } from "drizzle-orm/neon-http";
import * as schema from "./db/schema";
import { issueSetupCode } from "./services/admin-setup";

if (!process.env.DATABASE_URL) {
  try {
    process.loadEnvFile?.();
  } catch {}
}

const args: string[] = process.argv.slice(2);
const email = args.find((a) => !a.startsWith("--"))?.trim().toLowerCase();
const forceOwner = args.includes("--owner");
const url = process.env.DATABASE_URL?.trim();

if (!email || !url) {
  console.error("Usage: npm run admin:setup -- <email> [--owner]   (DATABASE_URL must be set)");
  process.exit(1);
}

const db = drizzle(neon(url), { schema });
const owners = (process.env.ADMIN_OWNER_EMAILS ?? "").split(",").map((s: string) => s.trim().toLowerCase()).filter(Boolean);

function fail(msg: string): never {
  console.error(msg);
  process.exit(1);
  throw new Error(msg);
}

try {
  const [found] = await db.select().from(schema.user).where(sql`lower(${schema.user.email}) = ${email}`).limit(1);
  const u = found ?? fail(`No Rabbit AI account uses ${email}. Sign up in the app first (Google sign-in is fine).`);
  if (u.banned) fail("That account is banned. Unban it first.");
  let role = u.role;
  if (role !== "admin" && role !== "owner") {
    if (!forceOwner && !owners.includes(email)) fail(`${email} isn't an admin. Add it to ADMIN_OWNER_EMAILS or pass --owner.`);
    role = "owner";
    await db.update(schema.user).set({ role }).where(eq(schema.user.id, u.id));
  }
  const { setupCode, expiresAt } = await issueSetupCode(db, u.id);
  await db.insert(schema.adminAuditLog).values({
    adminId: u.id, adminEmail: u.email, action: "admin.setup_code.issued", targetType: "user", targetId: u.id, details: { via: "cli", role },
  });
  console.log(`\nAdmin setup code for ${u.email} (${role}):\n\n    ${setupCode}\n\nSingle use. Expires ${expiresAt.toISOString()} (30 minutes).`);
  console.log("Open the admin app → Set up admin access, then enrol an authenticator app.\n");
} catch (e) {
  const msg = e instanceof Error ? ((e as Error & { cause?: Error }).cause?.message ?? e.message) : String(e);
  console.error("Failed:", msg);
  if (/read-only transaction/i.test(msg)) console.error("DATABASE_URL points at a read replica. Use the primary connection string.");
  if (/admin_factors|column .* does not exist/i.test(msg)) console.error("Run `npm run db:migrate` first.");
  process.exit(1);
}
