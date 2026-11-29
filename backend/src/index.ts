import { Hono } from "hono";
import { bodyLimit } from "hono/body-limit";
import { cors } from "hono/cors";
import { secureHeaders } from "hono/secure-headers";
import { allowedOrigins, authIpHeaders, createAuth, resetPasswordPage } from "./auth";
import { getDb } from "./db/client";
import type { AppEnv } from "./env";
import { HttpError, ProviderError, providerErrorMessage } from "./lib/errors";
import { rateLimit, requireSession } from "./middleware/session";
import { agentsRoute } from "./routes/agents";
import { chat } from "./routes/chat";
import { conversationsRoute } from "./routes/conversations";
import { feedback } from "./routes/feedback";
import { finetune } from "./routes/finetune";
import { keys } from "./routes/keys";
import { github } from "./routes/github";
import { profile } from "./routes/profile";
import { resume } from "./routes/resume";
import { assetLinks, shareApi, shareContinue, sharePage } from "./routes/share";
import { tuning } from "./routes/tuning";
import { files } from "./routes/files";
import { memory } from "./routes/memory";
import { runAutoRetrain } from "./services/retrain";
import type { Env } from "./env";
import { publicApi } from "./routes/public-api";
import { adminApp } from "./routes/admin";
import { emailPrefs, emailPublic } from "./routes/email";
import { getSettings } from "./services/settings";
import { mobileOAuth } from "./routes/mobile-oauth";
import { cliLogin } from "./routes/cli-login";

const app = new Hono<AppEnv>();

app.use("*", secureHeaders());
app.use("*", async (c, next) => {
  c.set("db", getDb(c.env.DATABASE_URL));
  await next();
});
// 1 MB for JSON; uploads (knowledge files, resumes) up to 9 MB.
const smallBody = bodyLimit({ maxSize: 1024 * 1024, onError: (c) => c.json({ error: "Request is too large (1 MB max)." }, 413) });
const uploadBody = bodyLimit({ maxSize: 11 * 1024 * 1024, onError: (c) => c.json({ error: "Files can be up to 10 MB." }, 413) });
const isUpload = (path: string) => /\/(knowledge\/upload|resume\/grade|knowledge|attachments)$/.test(path) && path.includes("/v1/");
app.use("*", (c, next) => (isUpload(c.req.path) ? uploadBody(c, next) : smallBody(c, next)));

const appCors = cors({
  origin: (origin, c) => (allowedOrigins(c.env).includes(origin) ? origin : null),
  credentials: true,
  allowHeaders: ["Content-Type", "Authorization"],
  allowMethods: ["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
  exposeHeaders: ["set-auth-token"],
  maxAge: 600,
});
app.use("/api/auth/*", appCors);
app.use("/v1/*", appCors);
app.use("/api/v1/*", cors({ origin: "*", allowHeaders: ["Content-Type", "Authorization"], allowMethods: ["GET", "POST", "OPTIONS"] }));

app.get("/health", (c) => c.json({
  ok: true,
  openModels: Boolean(c.env.AI),
  // Which client-IP header this host provides (name only), so per-user rate limiting can be confirmed.
  clientIpHeader: authIpHeaders(c.env).find((h) => c.req.header(h)) ?? null,
}));
app.on(["GET", "POST"], "/api/auth/*", async (c) => {
  // Registration can be closed from the admin panel; existing users can still sign in.
  if (c.req.method === "POST" && /\/sign-up\//.test(c.req.path) && !(await getSettings(c.get("db"))).registrationOpen) {
    return c.json({ error: "New sign-ups are closed right now." }, 403);
  }
  return createAuth(c.env, c.get("db")).handler(c.req.raw);
});
app.route("/auth/mobile", mobileOAuth);
app.get("/cli/login", cliLogin);
app.get("/s/:token", sharePage);
app.get("/.well-known/assetlinks.json", assetLinks);
app.route("/api/share", shareApi);
app.route("/email", emailPublic);
app.get("/reset-password", (c) => c.html(resetPasswordPage(c.req.query("token"), c.req.query("error"))));

const v1 = new Hono<AppEnv>();
v1.use("*", requireSession, rateLimit);
v1.route("/", chat);
v1.route("/", keys);
v1.route("/", profile);
v1.route("/", github);
v1.route("/", files);
v1.route("/", memory);
v1.route("/", emailPrefs);
v1.route("/", shareContinue);
v1.route("/resume", resume);
v1.route("/conversations", conversationsRoute);
v1.route("/messages", feedback);
v1.route("/agents", agentsRoute);
v1.route("/agents", finetune);
v1.route("/agents", tuning);
app.route("/v1", v1);
app.route("/api/v1", publicApi);
app.route("/admin/api", adminApp);

app.notFound((c) => c.json({ error: "Not found" }, 404));
app.onError((err, c) => {
  if (err instanceof HttpError) return c.json({ error: err.message }, err.status);
  // An AI provider failed (rate limit, unknown model, bad key…): say so instead of a generic 500.
  if (err instanceof ProviderError) {
    console.error("provider error", err.status, err.message.slice(0, 200));
    return c.json({ error: providerErrorMessage(err.status, "The AI provider") }, err.status === 429 ? 429 : 502);
  }
  // Never return internals; log only the error type and message (no headers, no bodies).
  console.error("unhandled", err.name, err.message.slice(0, 200));
  return c.json({ error: "Something went wrong on our side." }, 500);
});

export default {
  fetch: app.fetch,
  /** Hourly: let agents retrain themselves when they've collected enough new feedback. */
  async scheduled(_event: ScheduledController, env: Env, ctx: ExecutionContext) {
    ctx.waitUntil(runAutoRetrain(env).then((r) => r.length && console.log("auto-retrain", JSON.stringify(r))).catch((e) => console.error("auto-retrain failed", e instanceof Error ? e.message : e)));
  },
};
export { app };
