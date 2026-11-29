import type { Context } from "hono";

export function paging(c: Context, maxSize = 100) {
  const page = Math.max(1, Math.min(10_000, Number(c.req.query("page")) || 1));
  const pageSize = Math.max(1, Math.min(maxSize, Number(c.req.query("pageSize")) || 25));
  return { page, pageSize, offset: (page - 1) * pageSize };
}

export const num = (v: unknown) => (typeof v === "number" ? v : Number(v ?? 0) || 0);

export function iso(v: unknown): string | null {
  if (v === null || v === undefined) return null;
  if (v instanceof Date) return v.toISOString();
  const d = new Date(String(v));
  return Number.isNaN(d.getTime()) ? String(v) : d.toISOString();
}

export const isUuid = (s: string) => /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s);

/** Zero-fills a per-day series for the last [days] days (oldest first). */
export function fillDays<T extends Record<string, unknown>>(rows: T[], days: number, make: (day: string, row?: T) => Record<string, unknown>) {
  const byDay = new Map(rows.map((r) => [String(r.day).slice(0, 10), r]));
  const out: Record<string, unknown>[] = [];
  const today = new Date();
  for (let i = days - 1; i >= 0; i--) {
    const d = new Date(Date.UTC(today.getUTCFullYear(), today.getUTCMonth(), today.getUTCDate() - i)).toISOString().slice(0, 10);
    out.push(make(d, byDay.get(d)));
  }
  return out;
}
