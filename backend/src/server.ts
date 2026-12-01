/**
 * Node.js entry point (Render, Docker, any VPS). The Cloudflare Worker entry is src/index.ts;
 * this file reuses the same Hono app and supplies what Workers would otherwise provide:
 * env vars, waitUntil, the hourly retrain cron and a simple in-memory rate limiter.
 */
import { warmUpEmail } from "./lib/email";
import { serve } from "@hono/node-server";
import { app } from "./index";
import type { Env, RateLimiter } from "./env";
import { runAutoRetrain } from "./services/retrain";

function required(name: string): string {
  const v = process.env[name];
  if (!v) {
    console.error(`Missing required environment variable ${name}`);
    process.exit(1);
  }
  return v;
}

/** Fixed-window limiter: 60 requests per key per minute (matches wrangler.toml). */
function memoryRateLimiter(limit = 60, periodMs = 60_000): RateLimiter {
  const hits = new Map<string, { count: number; reset: number }>();
  setInterval(() => {
    const now = Date.now();
    for (const [k, v] of hits) if (v.reset <= now) hits.delete(k);
  }, periodMs).unref();
  return {
    async limit({ key }) {
      const now = Date.now();
      const h = hits.get(key);
      if (!h || h.reset <= now) {
        hits.set(key, { count: 1, reset: now + periodMs });
        return { success: true };
      }
      h.count++;
      return { success: h.count <= limit };
    },
  };
}

const port = Number(process.env.PORT ?? 8787);
// Render sets RENDER_EXTERNAL_URL (e.g. https://rabbit-ai-api.onrender.com).
const publicUrl = process.env.BETTER_AUTH_URL ?? process.env.RENDER_EXTERNAL_URL ?? `http://localhost:${port}`;

const env: Env = {
  APP_ENV: process.env.APP_ENV ?? "production",
  APP_URL: process.env.APP_URL ?? publicUrl,
  BETTER_AUTH_URL: publicUrl,
  BETTER_AUTH_SECRET: required("BETTER_AUTH_SECRET"),
  ALLOWED_ORIGINS: process.env.ALLOWED_ORIGINS ?? "",
  DATABASE_URL: required("DATABASE_URL"),
  KEY_ENCRYPTION_SECRET: required("KEY_ENCRYPTION_SECRET"),
  GOOGLE_CLIENT_ID: process.env.GOOGLE_CLIENT_ID,
  GOOGLE_CLIENT_SECRET: process.env.GOOGLE_CLIENT_SECRET,
  GITHUB_CLIENT_ID: process.env.GITHUB_CLIENT_ID,
  GITHUB_CLIENT_SECRET: process.env.GITHUB_CLIENT_SECRET,
  RESEND_API_KEY: process.env.RESEND_API_KEY,
  SMTP_HOST: process.env.SMTP_HOST,
  SMTP_PORT: process.env.SMTP_PORT,
  SMTP_USER: process.env.SMTP_USER,
  SMTP_PASS: process.env.SMTP_PASS,
  GROQ_API_KEY: process.env.GROQ_API_KEY,
  GROQ_DEFAULT_MODEL: process.env.GROQ_DEFAULT_MODEL,
  GEMINI_API_KEY: process.env.GEMINI_API_KEY,
  GEMINI_MODEL: process.env.GEMINI_MODEL,
  OPENAI_API_KEY: process.env.OPENAI_API_KEY,
  OPENAI_FREE_MODELS: process.env.OPENAI_FREE_MODELS,
  GEMINI_IMAGE_MODEL: process.env.GEMINI_IMAGE_MODEL,
  POLLINATIONS_API_KEY: process.env.POLLINATIONS_API_KEY,
  IMAGE_OPENAI: process.env.IMAGE_OPENAI,
  OPENAI_IMAGE_MODEL: process.env.OPENAI_IMAGE_MODEL,
  FREE_DAILY_MESSAGES: process.env.FREE_DAILY_MESSAGES,
  ADMIN_ENABLED: process.env.ADMIN_ENABLED,
  ADMIN_OWNER_EMAILS: process.env.ADMIN_OWNER_EMAILS,
  ADMIN_DEFAULT_PASSWORD: process.env.ADMIN_DEFAULT_PASSWORD,
  ADMIN_ORIGINS: process.env.ADMIN_ORIGINS,
  ADMIN_IP_ALLOWLIST: process.env.ADMIN_IP_ALLOWLIST,
  AUTH_IP_HEADERS: process.env.AUTH_IP_HEADERS,
  EMAIL_VERIFICATION: process.env.EMAIL_VERIFICATION,
  ANDROID_PACKAGE: process.env.ANDROID_PACKAGE,
  ANDROID_CERT_SHA256: process.env.ANDROID_CERT_SHA256,
  APP_DOWNLOAD_URL: process.env.APP_DOWNLOAD_URL,
  GITHUB_IMPORT_MAX_FILES: process.env.GITHUB_IMPORT_MAX_FILES,
  EMAIL_FROM: process.env.EMAIL_FROM,
  // Workers AI (Rabbit Open Models + embeddings) is Cloudflare-only; without it RAG uses keyword search.
  AI: undefined,
  RATE_LIMITER: memoryRateLimiter(),
};

const executionCtx = {
  waitUntil(p: Promise<unknown>) {
    p.catch((e) => console.error("background task failed", e instanceof Error ? e.message : e));
  },
  passThroughOnException() {},
  props: {},
} as unknown as ExecutionContext;

// Open the SMTP connection now so the first sign-up code goes out without a cold handshake.
void warmUpEmail(env);

serve({ fetch: (req) => app.fetch(req, env, executionCtx), port, hostname: "0.0.0.0" }, (info) => {
  console.log(`Rabbit AI API listening on :${info.port} (${publicUrl})`);
});

// Hourly self-retraining (the Worker uses a cron trigger for this).
setInterval(() => {
  runAutoRetrain(env)
    .then((r) => r.length && console.log("auto-retrain", JSON.stringify(r)))
    .catch((e) => console.error("auto-retrain failed", e instanceof Error ? e.message : e));
}, 60 * 60 * 1000).unref();
