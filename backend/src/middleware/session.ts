import { createMiddleware } from "hono/factory";
import { createAuth } from "../auth";
import type { AppEnv } from "../env";

export const requireSession = createMiddleware<AppEnv>(async (c, next) => {
  const auth = createAuth(c.env, c.get("db"));
  const s = await auth.api.getSession({ headers: c.req.raw.headers });
  if (!s) return c.json({ error: "Your session has expired. Log in again." }, 401);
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
