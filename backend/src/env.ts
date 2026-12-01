import type { DB } from "./db/client";

export interface RateLimiter {
  limit(options: { key: string }): Promise<{ success: boolean }>;
}

export interface Env {
  APP_ENV: string;
  APP_URL: string;
  BETTER_AUTH_URL: string;
  BETTER_AUTH_SECRET: string;
  ALLOWED_ORIGINS: string;
  DATABASE_URL: string;
  KEY_ENCRYPTION_SECRET: string;
  GOOGLE_CLIENT_ID?: string;
  GOOGLE_CLIENT_SECRET?: string;
  /** GitHub OAuth App (callback URL: <BETTER_AUTH_URL>/api/auth/callback/github). */
  GITHUB_CLIENT_ID?: string;
  GITHUB_CLIENT_SECRET?: string;
  RESEND_API_KEY?: string;
  /** SMTP sending (e.g. Gmail: smtp.gmail.com, 465, your Gmail, an App Password). Used instead of Resend when set. */
  SMTP_HOST?: string;
  SMTP_PORT?: string;
  SMTP_USER?: string;
  SMTP_PASS?: string;
  /** Server-owned Groq key that powers the free tier. */
  GROQ_API_KEY?: string;
  /** Groq model new chats default to (default: openai/gpt-oss-120b). */
  GROQ_DEFAULT_MODEL?: string;
  /** Server-owned Gemini key: free Gemini models (and image understanding) for all users. */
  GEMINI_API_KEY?: string;
  /** Preferred Gemini model for the free tier, listed first (e.g. gemini-3.8-flash). */
  GEMINI_MODEL?: string;
  /** Server-owned OpenAI key: OpenAI models for all users, on the shared daily allowance. */
  OPENAI_API_KEY?: string;
  /** Comma-separated OpenAI model IDs offered on the server key (default: gpt-4.1-mini,gpt-4o-mini). */
  OPENAI_FREE_MODELS?: string;
  /** Image generation: Gemini image model(s), comma-separated (default gemini-2.5-flash-image,…). */
  GEMINI_IMAGE_MODEL?: string;
  /** Pollinations API key (free at enter.pollinations.ai); without it anonymous access is rate-limited. */
  POLLINATIONS_API_KEY?: string;
  /** "true" lets image generation fall back to OpenAI gpt-image-1 (billed to the OpenAI key). */
  IMAGE_OPENAI?: string;
  OPENAI_IMAGE_MODEL?: string;
  FREE_DAILY_MESSAGES?: string;
  /** Admin panel: the /admin/api routes 404 unless this is "true". */
  ADMIN_ENABLED?: string;
  /** Comma-separated emails promoted to owner on their first admin sign-in. */
  ADMIN_OWNER_EMAILS?: string;
  /** First-time admin password for owners, used instead of a setup code until they enrol an authenticator. */
  ADMIN_DEFAULT_PASSWORD?: string;
  /** Comma-separated browser origins allowed to call the admin API (the admin web app). */
  ADMIN_ORIGINS?: string;
  /** Optional comma-separated client IPs allowed to reach the admin API. Empty = any IP. */
  ADMIN_IP_ALLOWLIST?: string;
  /** Comma-separated client-IP headers for rate limiting (default: cf-connecting-ip,true-client-ip,x-real-ip). */
  AUTH_IP_HEADERS?: string;
  /** "required" = email + password sign-ups must confirm a 6-digit code. Default: off. */
  EMAIL_VERIFICATION?: string;
  /** Android app id for App Links (default com.rabbitai.app). */
  ANDROID_PACKAGE?: string;
  /** Comma-separated SHA-256 signing-cert fingerprints of the Android app (enables App Links for /s/ share links). */
  ANDROID_CERT_SHA256?: string;
  /** Where shared-chat pages send people who don't have the app (Play Store / APK link). */
  APP_DOWNLOAD_URL?: string;
  GITHUB_IMPORT_MAX_FILES?: string;
  EMAIL_FROM?: string;
  AI?: Ai;
  RATE_LIMITER?: RateLimiter;
}

export interface SessionUser {
  id: string;
  email: string;
  name: string;
}

export interface AppEnv {
  Bindings: Env;
  Variables: {
    db: DB;
    user: SessionUser;
  };
}
