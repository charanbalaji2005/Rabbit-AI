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
  RESEND_API_KEY?: string;
  /** Server-owned Groq key that powers the free tier. */
  GROQ_API_KEY?: string;
  /** Server-owned Gemini key: free Gemini models (and image understanding) for all users. */
  GEMINI_API_KEY?: string;
  /** Preferred Gemini model for the free tier, listed first (e.g. gemini-3.8-flash). */
  GEMINI_MODEL?: string;
  /** Server-owned OpenAI key: OpenAI models for all users, on the shared daily allowance. */
  OPENAI_API_KEY?: string;
  /** Comma-separated OpenAI model IDs offered on the server key (default: gpt-4.1-mini,gpt-4o-mini). */
  OPENAI_FREE_MODELS?: string;
  FREE_DAILY_MESSAGES?: string;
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
