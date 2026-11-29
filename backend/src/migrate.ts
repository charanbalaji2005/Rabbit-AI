/**
 * Applies pending migrations from ./migrations over Neon's HTTP driver (no WebSocket needed).
 * Uses the same drizzle.__drizzle_migrations journal as `drizzle-kit migrate`, so either can be used.
 * Run with: npm run db:migrate
 */
import { neon } from "@neondatabase/serverless";
import { drizzle } from "drizzle-orm/neon-http";
import { migrate } from "drizzle-orm/neon-http/migrator";

if (!process.env.DATABASE_URL) {
  try {
    process.loadEnvFile?.();
  } catch {}
}

const url = process.env.DATABASE_URL?.trim();
if (!url) {
  console.error("DATABASE_URL is not set. On Render: service → Environment → add DATABASE_URL (your Neon connection string), then redeploy.");
  process.exit(1);
}
if (!/^postgres(ql)?:\/\//.test(url)) {
  console.error("DATABASE_URL must start with postgresql:// (paste the Neon connection string without quotes or a leading 'psql').");
  process.exit(1);
}

try {
  await migrate(drizzle(neon(url)), { migrationsFolder: "./migrations" });
  console.log("Migrations applied.");
} catch (e) {
  const err = e as Error & { cause?: Error };
  const msg = err.cause?.message ?? err.message;
  console.error("Migration failed:", msg);
  if (/read-only transaction/i.test(msg)) {
    console.error("DATABASE_URL points at a Neon READ REPLICA. In Neon → Connect, pick the primary compute (not the read replica) and use that connection string.");
  }
  process.exit(1);
}
