import { zValidator } from "@hono/zod-validator";
import { neon } from "@neondatabase/serverless";
import { sql } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { REDACTED, displayValue, isRowTypedColumn, isSecretColumn, looksSecret, sqlProblem } from "../../lib/admin-security";
import { type AdminEnv, auditAs, requireElevated, requireOwner } from "./guard";
import { iso, num } from "./util";

/** Database management: overview, table browser with redaction, read-only SQL console and maintenance. */
export const adminDb = new Hono<AdminEnv>();

const MAX_ROWS = 500;

adminDb.get("/overview", async (c) => {
  const db = c.get("db");
  const [info, conns, tables, migrations] = await Promise.all([
    db.execute(sql`select current_database() as name, pg_database_size(current_database())::bigint as size, version() as version`),
    db.execute(sql`select count(*)::int as n from pg_stat_activity where datname = current_database()`),
    db.execute(sql`select count(*)::int as n from information_schema.tables where table_schema = 'public' and table_type = 'BASE TABLE'`),
    db.execute(sql`select id, hash, created_at from drizzle.__drizzle_migrations order by id`).catch(() => ({ rows: [] as Record<string, unknown>[] })),
  ]);
  const i = info.rows[0] ?? {};
  return c.json({
    database: { name: i.name, sizeBytes: num(i.size), version: String(i.version ?? "").split(",")[0] },
    connections: num(conns.rows[0]?.n),
    tables: num(tables.rows[0]?.n),
    migrations: migrations.rows.map((m) => ({ id: num(m.id), hash: String(m.hash ?? "").slice(0, 12), createdAt: iso(m.created_at ? Number(m.created_at) : null) })),
  });
});

async function publicTables(db: AdminEnv["Variables"]["db"]) {
  const r = await db.execute(sql`
    select c.relname as name, greatest(c.reltuples, 0)::bigint as rows,
      pg_total_relation_size(c.oid)::bigint as total_bytes, pg_indexes_size(c.oid)::bigint as index_bytes
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r' order by pg_total_relation_size(c.oid) desc`);
  return r.rows.map((t) => ({ name: String(t.name), rows: num(t.rows), totalBytes: num(t.total_bytes), indexBytes: num(t.index_bytes) }));
}

adminDb.get("/tables", async (c) => c.json({ tables: await publicTables(c.get("db")) }));

adminDb.get("/tables/:name", async (c) => {
  const db = c.get("db");
  const name = c.req.param("name");
  // Only real tables in the public schema; the name is then quoted as an identifier.
  if (!(await publicTables(db)).some((t) => t.name === name)) return c.json({ error: "Table not found." }, 404);
  const page = Math.max(1, Number(c.req.query("page")) || 1);
  const pageSize = Math.max(1, Math.min(100, Number(c.req.query("pageSize")) || 50));
  const cols = await db.execute(sql`
    select column_name, data_type, is_nullable = 'YES' as nullable from information_schema.columns
    where table_schema = 'public' and table_name = ${name} order by ordinal_position`);
  const columns = cols.rows.map((r) => ({ name: String(r.column_name), type: String(r.data_type), nullable: Boolean(r.nullable) }));
  const ident = sql.identifier(name);
  // Order by created_at when the table has it, newest first.
  const order = columns.some((col) => col.name === "created_at") ? sql`order by created_at desc` : sql``;
  const [rows, total] = await Promise.all([
    db.execute(sql`select * from ${ident} ${order} limit ${pageSize} offset ${(page - 1) * pageSize}`),
    db.execute(sql`select count(*)::int as n from ${ident}`),
  ]);
  await auditAs(c, "db.table.viewed", "table", name, { page });
  return c.json({
    table: name,
    columns,
    rows: rows.rows.map((r) => Object.fromEntries(columns.map((col) => [col.name, displayValue(col.name, r[col.name])]))),
    total: num(total.rows[0]?.n), page, pageSize,
    redacted: columns.filter((col) => isSecretColumn(col.name)).map((col) => col.name),
  });
});

adminDb.post("/query", requireOwner, requireElevated, zValidator("json", z.object({ sql: z.string().max(10_000) })), async (c) => {
  const text = c.req.valid("json").sql.trim().replace(/;\s*$/, "");
  const problem = sqlProblem(text);
  if (problem) {
    await auditAs(c, "db.query.blocked", "sql", undefined, { sql: text.slice(0, 2000), reason: problem });
    return c.json({ error: problem }, 422);
  }
  // Cap rows for plain queries by wrapping them; EXPLAIN/SHOW can't be wrapped and return few rows anyway.
  const wrappable = /^\s*(select|with|table|values)\b/i.test(text);
  const query = wrappable ? `select * from (${text}) as _q limit ${MAX_ROWS + 1}` : text;
  const client = neon(c.env.DATABASE_URL);
  const started = Date.now();
  try {
    const results = await client.transaction(
      (tx) => [tx.query("set local statement_timeout = '5s'"), tx.query("set local lock_timeout = '1s'"), tx.query(query)],
      { readOnly: true, arrayMode: true, fullResults: true, isolationLevel: "RepeatableRead" },
    );
    const result = results[results.length - 1]!;
    const fields = result.fields.map((f) => ({ name: f.name, hidden: isSecretColumn(f.name) || isRowTypedColumn(f.dataTypeID) }));
    const raw = result.rows as unknown[][];
    const truncated = raw.length > MAX_ROWS;
    const rows = raw.slice(0, MAX_ROWS).map((row) =>
      row.map((v, i) => (fields[i]!.hidden || looksSecret(v) ? REDACTED : displayValue(fields[i]!.name, v, 1000))));
    const durationMs = Date.now() - started;
    await auditAs(c, "db.query", "sql", undefined, { sql: text.slice(0, 2000), rows: rows.length, durationMs });
    return c.json({ columns: fields.map((f) => f.name), rows, rowCount: rows.length, truncated, durationMs });
  } catch (e) {
    const msg = (e instanceof Error ? e.message : String(e)).slice(0, 300);
    await auditAs(c, "db.query.failed", "sql", undefined, { sql: text.slice(0, 2000), error: msg });
    return c.json({ error: /read-only/i.test(msg) ? "The console is read-only." : `Query failed: ${msg}` }, 422);
  }
});

const maintenanceBody = z.object({
  action: z.enum(["analyze", "purge_expired_sessions", "purge_expired_verifications", "purge_usage_logs", "purge_free_usage"]),
  days: z.number().int().min(1).max(3650).optional(),
});

adminDb.post("/maintenance", requireElevated, zValidator("json", maintenanceBody), async (c) => {
  const db = c.get("db");
  const { action, days } = c.req.valid("json");
  let affected = 0;
  let message = "";
  switch (action) {
    case "analyze":
      await db.execute(sql`analyze`);
      message = "Planner statistics refreshed for every table.";
      break;
    case "purge_expired_sessions": {
      const r = await db.execute(sql`delete from session where expires_at < now()`);
      const a = await db.execute(sql`delete from admin_sessions where expires_at < now() - interval '7 days' or revoked_at < now() - interval '7 days'`);
      affected = num(r.rowCount) + num(a.rowCount);
      message = `Removed ${affected} expired sessions.`;
      break;
    }
    case "purge_expired_verifications": {
      const r = await db.execute(sql`delete from verification where expires_at < now()`);
      affected = num(r.rowCount);
      message = `Removed ${affected} expired verification tokens.`;
      break;
    }
    case "purge_usage_logs": {
      if (!days || days < 7) return c.json({ error: "Keep at least 7 days of usage logs." }, 422);
      const r = await db.execute(sql`delete from usage_logs where created_at < now() - make_interval(days => ${days})`);
      affected = num(r.rowCount);
      message = `Removed ${affected} usage log rows older than ${days} days.`;
      break;
    }
    case "purge_free_usage": {
      if (!days || days < 2) return c.json({ error: "Keep at least 2 days of free-tier counters." }, 422);
      const r = await db.execute(sql`delete from free_usage where day < current_date - ${days}::int`);
      affected = num(r.rowCount);
      message = `Removed ${affected} free-tier counters older than ${days} days.`;
      break;
    }
  }
  await auditAs(c, "db.maintenance", "database", action, { days, affected });
  return c.json({ ok: true, affected, message });
});
