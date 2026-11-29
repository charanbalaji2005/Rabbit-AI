import { Hono } from "hono";
import { cors } from "hono/cors";
import { clientIp } from "../../lib/admin-security";
import { adminAuth } from "./auth";
import { adminContent } from "./content";
import { adminDb } from "./database";
import { adminEmails } from "./emails";
import { adminServerKeys } from "./server-keys";
import { type AdminEnv, requireAdmin } from "./guard";
import { adminInsights } from "./insights";
import { adminUsers } from "./users";

const list = (v: string | undefined) => (v ?? "").split(",").map((s) => s.trim()).filter(Boolean);

/**
 * Admin API, mounted at /admin/api. Layers, outermost first:
 *  1. Kill switch: 404 unless ADMIN_ENABLED=true (nothing reveals the panel exists).
 *  2. No-store / no-index headers on every response.
 *  3. CORS limited to ADMIN_ORIGINS (separate from the app's origins).
 *  4. Optional IP allowlist (ADMIN_IP_ALLOWLIST).
 *  5. Per-IP rate limit.
 *  6. Admin session (password + TOTP, device-bound, idle and absolute expiry), then owner/elevation
 *     checks on sensitive routes. Every action is written to the append-only audit log.
 */
export const adminApp = new Hono<AdminEnv>();

adminApp.use("*", async (c, next) => {
  if (c.env.ADMIN_ENABLED !== "true") return c.json({ error: "Not found" }, 404);
  await next();
  c.header("Cache-Control", "no-store, max-age=0");
  c.header("Pragma", "no-cache");
  c.header("X-Robots-Tag", "noindex, nofollow");
  c.header("Referrer-Policy", "no-referrer");
  c.header("X-Content-Type-Options", "nosniff");
});

adminApp.use("*", cors({
  origin: (origin, c) => (list(c.env.ADMIN_ORIGINS).includes(origin) ? origin : null),
  allowHeaders: ["Content-Type", "Authorization"],
  allowMethods: ["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
  maxAge: 600,
}));

adminApp.use("*", async (c, next) => {
  const allow = list(c.env.ADMIN_IP_ALLOWLIST);
  if (allow.length && !allow.includes(clientIp(c.req.raw.headers))) return c.json({ error: "Not found" }, 404);
  const limiter = c.env.RATE_LIMITER;
  if (limiter && !(await limiter.limit({ key: `admin:${clientIp(c.req.raw.headers)}` })).success) {
    return c.json({ error: "Too many requests. Slow down." }, 429);
  }
  await next();
});

adminApp.use("*", requireAdmin);
adminApp.route("/auth", adminAuth);
adminApp.route("/users", adminUsers);
adminApp.route("/", adminContent);
adminApp.route("/", adminInsights);
adminApp.route("/db", adminDb);
adminApp.route("/emails", adminEmails);
adminApp.route("/server-keys", adminServerKeys);
adminApp.notFound((c) => c.json({ error: "Not found" }, 404));
