import { sql } from "drizzle-orm";
import {
  boolean, customType, date, index, integer, jsonb, pgTable, primaryKey, real, smallint, text, timestamp, uniqueIndex, uuid, vector,
} from "drizzle-orm/pg-core";

const tsvector = customType<{ data: string }>({ dataType: () => "tsvector" });

export const EMBED_DIM = 768;

const createdAt = () => timestamp("created_at", { withTimezone: true }).notNull().defaultNow();
const updatedAt = () => timestamp("updated_at", { withTimezone: true }).notNull().defaultNow();

/* ---------- Better Auth tables (names/fields required by Better Auth) ---------- */

export const user = pgTable("user", {
  id: text("id").primaryKey(),
  name: text("name").notNull(),
  email: text("email").notNull().unique(),
  emailVerified: boolean("email_verified").notNull().default(false),
  image: text("image"),
  /** user | admin | owner. Only the admin API reads or changes this; Better Auth ignores it. */
  role: text("role").notNull().default("user"),
  banned: boolean("banned").notNull().default(false),
  banReason: text("ban_reason"),
  bannedAt: timestamp("banned_at", { withTimezone: true }),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
});

export const session = pgTable("session", {
  id: text("id").primaryKey(),
  expiresAt: timestamp("expires_at", { withTimezone: true }).notNull(),
  token: text("token").notNull().unique(),
  ipAddress: text("ip_address"),
  userAgent: text("user_agent"),
  userId: text("user_id").notNull().references(() => user.id, { onDelete: "cascade" }),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
}, (t) => [index("session_user_idx").on(t.userId)]);

export const account = pgTable("account", {
  id: text("id").primaryKey(),
  accountId: text("account_id").notNull(),
  providerId: text("provider_id").notNull(),
  userId: text("user_id").notNull().references(() => user.id, { onDelete: "cascade" }),
  accessToken: text("access_token"),
  refreshToken: text("refresh_token"),
  idToken: text("id_token"),
  accessTokenExpiresAt: timestamp("access_token_expires_at", { withTimezone: true }),
  refreshTokenExpiresAt: timestamp("refresh_token_expires_at", { withTimezone: true }),
  scope: text("scope"),
  password: text("password"),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
}, (t) => [index("account_user_idx").on(t.userId)]);

export const verification = pgTable("verification", {
  id: text("id").primaryKey(),
  identifier: text("identifier").notNull(),
  value: text("value").notNull(),
  expiresAt: timestamp("expires_at", { withTimezone: true }).notNull(),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
});

/* ---------- Rabbit AI tables ---------- */

export interface ApiKeySettings {
  rateLimitPerMinute?: number;
  dailyCap?: number;
  maxTokens?: number;
  temperature?: number;
  allowSystemPrompt?: boolean;
  allowedOrigins?: string[];
  webSearch?: boolean;
}

const userRef = () => text("user_id").notNull().references(() => user.id, { onDelete: "cascade" });

export const profiles = pgTable("profiles", {
  userId: text("user_id").primaryKey().references(() => user.id, { onDelete: "cascade" }),
  website: text("website"),
  country: text("country"),
  languages: jsonb("languages").$type<string[]>().notNull().default([]),
  linkedin: text("linkedin"),
  avatarData: text("avatar_data"),
  preferences: jsonb("preferences").$type<Record<string, unknown>>().notNull().default({}),
  chatLockHash: text("chat_lock_hash"),
  chatLockSalt: text("chat_lock_salt"),
  lockFailures: integer("lock_failures").notNull().default(0),
  lockedUntil: timestamp("locked_until", { withTimezone: true }),
  /** Personal memory across all chats (stored in Neon). */
  memoryEnabled: boolean("memory_enabled").notNull().default(true),
  memoryAuto: boolean("memory_auto").notNull().default(true),
  updatedAt: updatedAt(),
});

/** BYOK vault. Keys are AES-256-GCM encrypted with KEY_ENCRYPTION_SECRET; plaintext is never stored. */
export const providerKeys = pgTable("provider_keys", {
  id: uuid("id").primaryKey().defaultRandom(),
  userId: userRef(),
  provider: text("provider").notNull(),
  ciphertext: text("ciphertext").notNull(),
  iv: text("iv").notNull(),
  keyHint: text("key_hint").notNull(),
  baseUrl: text("base_url"),
  enabled: boolean("enabled").notNull().default(true),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
}, (t) => [uniqueIndex("provider_keys_user_provider_uq").on(t.userId, t.provider)]);

export const agents = pgTable("agents", {
  id: uuid("id").primaryKey().defaultRandom(),
  userId: userRef(),
  name: text("name").notNull(),
  description: text("description").notNull().default(""),
  systemPrompt: text("system_prompt").notNull().default(""),
  provider: text("provider").notNull(),
  model: text("model").notNull(),
  temperature: real("temperature").notNull().default(0.7),
  color: text("color").notNull().default("aurora"),
  learningEnabled: boolean("learning_enabled").notNull().default(true),
  memoryEnabled: boolean("memory_enabled").notNull().default(true),
  /** adaptive: store useful learnings automatically · passive: suggest, user approves · manual: only explicit "remember…" */
  learningMode: text("learning_mode").notNull().default("adaptive"),
  avatarStyle: text("avatar_style").notNull().default("sphere"),
  /** off | auto | always */
  webSearch: text("web_search").notNull().default("auto"),
  /** Retrain itself (instant tune) when enough new approved examples arrive; applied only if it scores better. */
  autoRetrain: boolean("auto_retrain").notNull().default(true),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
}, (t) => [index("agents_user_idx").on(t.userId)]);

export const knowledgeSources = pgTable("knowledge_sources", {
  id: uuid("id").primaryKey().defaultRandom(),
  agentId: uuid("agent_id").notNull().references(() => agents.id, { onDelete: "cascade" }),
  userId: userRef(),
  title: text("title").notNull(),
  sourceType: text("source_type").notNull().default("text"),
  charCount: integer("char_count").notNull().default(0),
  createdAt: createdAt(),
}, (t) => [index("knowledge_sources_agent_idx").on(t.agentId)]);

export const knowledgeChunks = pgTable("knowledge_chunks", {
  id: uuid("id").primaryKey().defaultRandom(),
  sourceId: uuid("source_id").notNull().references(() => knowledgeSources.id, { onDelete: "cascade" }),
  agentId: uuid("agent_id").notNull().references(() => agents.id, { onDelete: "cascade" }),
  ordinal: integer("ordinal").notNull().default(0),
  content: text("content").notNull(),
  embedding: vector("embedding", { dimensions: EMBED_DIM }),
  tsv: tsvector("tsv").generatedAlwaysAs(sql`to_tsvector('english', content)`),
}, (t) => [
  index("knowledge_chunks_agent_idx").on(t.agentId),
  index("knowledge_chunks_tsv_idx").using("gin", t.tsv),
  index("knowledge_chunks_embedding_idx").using("hnsw", t.embedding.op("vector_cosine_ops")),
]);

export const conversations = pgTable("conversations", {
  id: uuid("id").primaryKey().defaultRandom(),
  userId: userRef(),
  agentId: uuid("agent_id").references(() => agents.id, { onDelete: "set null" }),
  title: text("title").notNull().default("New chat"),
  provider: text("provider").notNull(),
  model: text("model").notNull(),
  pinned: boolean("pinned").notNull().default(false),
  archived: boolean("archived").notNull().default(false),
  /** Public read-only link token, set by the "share" chat tool. */
  shareToken: text("share_token").unique(),
  /** Locked chats are hidden and need a PIN unlock token to open (enforced server-side). */
  locked: boolean("locked").notNull().default(false),
  sharedAt: timestamp("shared_at", { withTimezone: true }),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
}, (t) => [index("conversations_user_updated_idx").on(t.userId, t.updatedAt)]);

export const messages = pgTable("messages", {
  id: uuid("id").primaryKey().defaultRandom(),
  conversationId: uuid("conversation_id").notNull().references(() => conversations.id, { onDelete: "cascade" }),
  userId: userRef(),
  role: text("role").notNull(),
  content: text("content").notNull().default(""),
  provider: text("provider"),
  model: text("model"),
  status: text("status").notNull().default("complete"),
  feedback: smallint("feedback").notNull().default(0),
  feedbackNote: text("feedback_note"),
  usage: jsonb("usage").$type<Record<string, unknown>>(),
  createdAt: createdAt(),
}, (t) => [index("messages_conversation_idx").on(t.conversationId, t.createdAt)]);

/** What an agent has learned: manual facts, user preferences, lessons distilled from feedback. */
export const agentMemories = pgTable("agent_memories", {
  id: uuid("id").primaryKey().defaultRandom(),
  agentId: uuid("agent_id").notNull().references(() => agents.id, { onDelete: "cascade" }),
  userId: userRef(),
  content: text("content").notNull(),
  category: text("category").notNull().default("fact"),
  source: text("source").notNull().default("manual"),
  enabled: boolean("enabled").notNull().default(true),
  /** active | suggested (awaiting approval in passive mode) */
  status: text("status").notNull().default("active"),
  /** Why the agent learned this, shown to the user. */
  reason: text("reason"),
  confidence: real("confidence").notNull().default(1),
  pinned: boolean("pinned").notNull().default(false),
  embedding: vector("embedding", { dimensions: EMBED_DIM }),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
}, (t) => [index("agent_memories_agent_idx").on(t.agentId)]);

/** Traceable learning timeline: every change to what an agent knows. */
export const learningEvents = pgTable("learning_events", {
  id: uuid("id").primaryKey().defaultRandom(),
  agentId: uuid("agent_id").notNull().references(() => agents.id, { onDelete: "cascade" }),
  userId: userRef(),
  type: text("type").notNull(),
  summary: text("summary").notNull(),
  createdAt: createdAt(),
}, (t) => [index("learning_events_agent_idx").on(t.agentId, t.createdAt)]);

/** Approved input/output pairs: used as few-shot examples and as a fine-tuning dataset. */
export const agentExamples = pgTable("agent_examples", {
  id: uuid("id").primaryKey().defaultRandom(),
  agentId: uuid("agent_id").notNull().references(() => agents.id, { onDelete: "cascade" }),
  userId: userRef(),
  input: text("input").notNull(),
  output: text("output").notNull(),
  source: text("source").notNull().default("manual"),
  sourceMessageId: uuid("source_message_id").unique(),
  approved: boolean("approved").notNull().default(true),
  createdAt: createdAt(),
}, (t) => [index("agent_examples_agent_idx").on(t.agentId)]);

/** Keys that let the user's own apps call one agent. Only a SHA-256 hash is stored. */
export const agentApiKeys = pgTable("agent_api_keys", {
  id: uuid("id").primaryKey().defaultRandom(),
  agentId: uuid("agent_id").notNull().references(() => agents.id, { onDelete: "cascade" }),
  userId: userRef(),
  name: text("name").notNull(),
  keyPrefix: text("key_prefix").notNull(),
  keyHash: text("key_hash").notNull().unique(),
  scopes: jsonb("scopes").$type<string[]>().notNull().default(["chat"]),
  settings: jsonb("settings").$type<ApiKeySettings>().notNull().default({}),
  expiresAt: timestamp("expires_at", { withTimezone: true }),
  requestCount: integer("request_count").notNull().default(0),
  lastUsedAt: timestamp("last_used_at", { withTimezone: true }),
  revokedAt: timestamp("revoked_at", { withTimezone: true }),
  createdAt: createdAt(),
}, (t) => [index("agent_api_keys_agent_idx").on(t.agentId)]);

export const finetuneJobs = pgTable("finetune_jobs", {
  id: uuid("id").primaryKey().defaultRandom(),
  agentId: uuid("agent_id").notNull().references(() => agents.id, { onDelete: "cascade" }),
  userId: userRef(),
  provider: text("provider").notNull(),
  externalJobId: text("external_job_id").notNull(),
  baseModel: text("base_model").notNull(),
  status: text("status").notNull(),
  fineTunedModel: text("fine_tuned_model"),
  error: text("error"),
  exampleCount: integer("example_count").notNull().default(0),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
}, (t) => [index("finetune_jobs_agent_idx").on(t.agentId)]);

export const usageLogs = pgTable("usage_logs", {
  id: uuid("id").primaryKey().defaultRandom(),
  userId: userRef(),
  agentId: uuid("agent_id"),
  source: text("source").notNull(),
  provider: text("provider").notNull(),
  model: text("model").notNull(),
  status: text("status").notNull(),
  durationMs: integer("duration_ms").notNull().default(0),
  apiKeyId: uuid("api_key_id"),
  createdAt: createdAt(),
}, (t) => [index("usage_logs_user_idx").on(t.userId, t.createdAt), index("usage_logs_key_idx").on(t.apiKeyId, t.createdAt)]);

/** Daily message counter for the shared free Groq tier. */
export const freeUsage = pgTable("free_usage", {
  userId: userRef(),
  day: date("day").notNull(),
  count: integer("count").notNull().default(0),
}, (t) => [primaryKey({ columns: [t.userId, t.day] })]);

export const resumeGrades = pgTable("resume_grades", {
  id: uuid("id").primaryKey().defaultRandom(),
  userId: userRef(),
  agentId: uuid("agent_id").references(() => agents.id, { onDelete: "set null" }),
  fileName: text("file_name").notNull(),
  resumeText: text("resume_text").notNull(),
  jobDescription: text("job_description"),
  githubUsername: text("github_username"),
  result: jsonb("result").$type<Record<string, unknown>>().notNull(),
  overall: integer("overall").notNull(),
  correctedOverall: integer("corrected_overall"),
  correctionNote: text("correction_note"),
  provider: text("provider").notNull(),
  model: text("model").notNull(),
  createdAt: createdAt(),
}, (t) => [index("resume_grades_user_idx").on(t.userId, t.createdAt)]);

/** Tuning runs: free prompt optimisation (measured on held-out examples) and weight fine-tunes. */
export const tuningRuns = pgTable("tuning_runs", {
  id: uuid("id").primaryKey().defaultRandom(),
  agentId: uuid("agent_id").notNull().references(() => agents.id, { onDelete: "cascade" }),
  userId: userRef(),
  kind: text("kind").notNull(),
  goal: text("goal").notNull().default(""),
  status: text("status").notNull(),
  baselineScore: real("baseline_score"),
  tunedScore: real("tuned_score"),
  promptBefore: text("prompt_before"),
  promptAfter: text("prompt_after"),
  details: jsonb("details").$type<Record<string, unknown>>().notNull().default({}),
  applied: boolean("applied").notNull().default(false),
  createdAt: createdAt(),
}, (t) => [index("tuning_runs_agent_idx").on(t.agentId, t.createdAt)]);

/** Files attached in chat. Text is extracted on upload; images are kept for vision models. */
export const attachments = pgTable("attachments", {
  id: uuid("id").primaryKey().defaultRandom(),
  userId: userRef(),
  conversationId: uuid("conversation_id").references(() => conversations.id, { onDelete: "cascade" }),
  messageId: uuid("message_id").references(() => messages.id, { onDelete: "set null" }),
  name: text("name").notNull(),
  mime: text("mime").notNull(),
  size: integer("size").notNull(),
  kind: text("kind").notNull(),
  status: text("status").notNull(),
  error: text("error"),
  text: text("text"),
  imageData: text("image_data"),
  meta: jsonb("meta").$type<Record<string, unknown>>().notNull().default({}),
  createdAt: createdAt(),
}, (t) => [index("attachments_user_idx").on(t.userId, t.createdAt), index("attachments_conversation_idx").on(t.conversationId)]);

/** Personal memory: what Rabbit AI knows about the user across every chat (Neon + pgvector). */
export const userMemories = pgTable("user_memories", {
  id: uuid("id").primaryKey().defaultRandom(),
  userId: userRef(),
  content: text("content").notNull(),
  category: text("category").notNull().default("fact"),
  source: text("source").notNull().default("manual"),
  reason: text("reason"),
  enabled: boolean("enabled").notNull().default(true),
  pinned: boolean("pinned").notNull().default(false),
  embedding: vector("embedding", { dimensions: EMBED_DIM }),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
}, (t) => [
  index("user_memories_user_idx").on(t.userId, t.updatedAt),
  index("user_memories_embedding_idx").using("hnsw", t.embedding.op("vector_cosine_ops")),
]);

/* ---------- Admin panel ---------- */

/**
 * Admin credentials, separate from the app login: a dedicated admin password (PBKDF2-SHA256) plus a TOTP
 * second factor whose secret is AES-256-GCM encrypted like provider keys. Access starts from a single-use
 * setup code issued on the server (npm run admin:setup) or by an owner.
 */
export const adminFactors = pgTable("admin_factors", {
  userId: text("user_id").primaryKey().references(() => user.id, { onDelete: "cascade" }),
  passwordHash: text("password_hash"),
  setupCodeHash: text("setup_code_hash"),
  setupExpiresAt: timestamp("setup_expires_at", { withTimezone: true }),
  secretCiphertext: text("secret_ciphertext"),
  secretIv: text("secret_iv"),
  enabled: boolean("enabled").notNull().default(false),
  /** Last accepted 30-second step: a code can never be used twice. */
  lastStep: integer("last_step").notNull().default(0),
  /** SHA-256 hashes of single-use recovery codes. */
  recoveryHashes: jsonb("recovery_hashes").$type<string[]>().notNull().default([]),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
});

/** Admin sessions are separate from app sessions: short-lived, hashed, revocable, bound to a device. */
export const adminSessions = pgTable("admin_sessions", {
  id: uuid("id").primaryKey().defaultRandom(),
  userId: text("user_id").notNull().references(() => user.id, { onDelete: "cascade" }),
  tokenHash: text("token_hash").notNull().unique(),
  ip: text("ip"),
  userAgent: text("user_agent"),
  uaHash: text("ua_hash").notNull(),
  elevatedUntil: timestamp("elevated_until", { withTimezone: true }),
  lastSeenAt: timestamp("last_seen_at", { withTimezone: true }).notNull().defaultNow(),
  expiresAt: timestamp("expires_at", { withTimezone: true }).notNull(),
  revokedAt: timestamp("revoked_at", { withTimezone: true }),
  createdAt: createdAt(),
}, (t) => [index("admin_sessions_user_idx").on(t.userId)]);

/** Append-only record of every admin sign-in and action. The API never updates or deletes rows. */
export const adminAuditLog = pgTable("admin_audit_log", {
  id: uuid("id").primaryKey().defaultRandom(),
  adminId: text("admin_id"),
  adminEmail: text("admin_email"),
  action: text("action").notNull(),
  targetType: text("target_type"),
  targetId: text("target_id"),
  details: jsonb("details").$type<Record<string, unknown>>().notNull().default({}),
  ip: text("ip"),
  userAgent: text("user_agent"),
  createdAt: createdAt(),
}, (t) => [index("admin_audit_created_idx").on(t.createdAt), index("admin_audit_action_idx").on(t.action, t.createdAt)]);

/** Failed admin sign-ins per email+IP, for lockout. */
export const adminLoginAttempts = pgTable("admin_login_attempts", {
  key: text("key").primaryKey(),
  failures: integer("failures").notNull().default(0),
  windowStart: timestamp("window_start", { withTimezone: true }).notNull().defaultNow(),
  lockedUntil: timestamp("locked_until", { withTimezone: true }),
});

/** Runtime settings the owner can change from the admin panel. */
export const appSettings = pgTable("app_settings", {
  key: text("key").primaryKey(),
  value: jsonb("value").$type<unknown>().notNull(),
  updatedBy: text("updated_by"),
  updatedAt: updatedAt(),
});

/**
 * Server-owned AI keys for the free tier (groq | gemini | openai), tried in priority order with
 * automatic failover. Encrypted with KEY_ENCRYPTION_SECRET like provider keys; only a hint is shown.
 */
export const serverKeys = pgTable("server_keys", {
  id: uuid("id").primaryKey(),
  provider: text("provider").notNull(),
  label: text("label").notNull(),
  ciphertext: text("ciphertext").notNull(),
  iv: text("iv").notNull(),
  keyHint: text("key_hint").notNull(),
  priority: integer("priority").notNull().default(100),
  enabled: boolean("enabled").notNull().default(true),
  /** active | cooldown | invalid */
  status: text("status").notNull().default("active"),
  cooldownUntil: timestamp("cooldown_until", { withTimezone: true }),
  lastError: text("last_error"),
  lastErrorAt: timestamp("last_error_at", { withTimezone: true }),
  lastUsedAt: timestamp("last_used_at", { withTimezone: true }),
  successCount: integer("success_count").notNull().default(0),
  failureCount: integer("failure_count").notNull().default(0),
  createdBy: text("created_by"),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
}, (t) => [index("server_keys_provider_idx").on(t.provider, t.priority)]);
