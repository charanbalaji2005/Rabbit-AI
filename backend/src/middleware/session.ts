import { createMiddleware } from "hono/factory";
import { eq } from "drizzle-orm";
import { createAuth } from "../auth";
import { user as userTable } from "../db/schema";
import type { AppEnv } from "../env";
import { getSettings } from "../services/settings";

export const requireSession = createMiddleware<AppEnv>(async (c, next) => {
  const auth = createAuth(c.env, c.get("db"));
  const s = await auth.api.getSession({ headers: c.req.raw.headers });
  if (!s) return c.json({ error: "Your session has expired. Log in again." }, 401);
  // Ban and maintenance checks run on every request, so they take effect immediately.
  const db = c.get("db");
  const [[u], settings] = await Promise.all([
    db.select({ banned: userTable.banned, role: userTable.role }).from(userTable).where(eq(userTable.id, s.user.id)).limit(1),
    getSettings(db),
  ]);
  if (u?.banned) return c.json({ error: "This account has been suspended. Contact support if you think this is a mistake." }, 403);
  if (settings.maintenanceMode && u?.role !== "admin" && u?.role !== "owner") {
    return c.json({ error: settings.maintenanceMessage, code: "maintenance" }, 503);
  }
  c.set("user", { id: s.user.id, email: s.user.email, name: s.user.name });
  await next();
});

export const rateLimit = createMiddleware<AppEnv>(async (c, next) => {
  const limiter = c.env.RATE_LIMITER;
  if (limiter) {
    const key = c.get("user")?.id ?? c.req.header("cf-connecting-ip") ?? "anon";
    const { success } = await limiter.limit({ key });
    if (!success) return c.json({ error: "Too many requests. Slow down and try again." }, 429);
  }
  await next();
});
