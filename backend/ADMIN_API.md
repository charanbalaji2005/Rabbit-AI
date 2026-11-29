# Rabbit AI Admin API

Base URL: `<API>/admin/api`. JSON in and out. Errors are `{ "error": "message", "code"?: "..." }`.
Every route except `/auth/login` and `/auth/verify` needs `Authorization: Bearer <admin token>`.

The admin API is disabled (404) unless `ADMIN_ENABLED=true`. Browser access is limited to `ADMIN_ORIGINS`,
and `ADMIN_IP_ALLOWLIST` (comma-separated IPs) can restrict it further.

## Roles

- `user`: no admin access.
- `admin`: can view everything and moderate (ban, revoke, delete content).
- `owner`: everything, plus role changes, settings and the SQL console.

`npm run admin:setup -- <email>` promotes an email listed in `ADMIN_OWNER_EMAILS` (or any email, with `--owner`) to `owner` and issues its first setup code.

## Elevation (step-up)

Routes marked **[elevated]** need a TOTP code confirmed within the last 10 minutes.
Without it they return `403 { error, code: "elevation_required" }`. Call `POST /auth/elevate` and then retry.
Routes marked **[owner]** return `403 { code: "owner_required" }` for admins.

## Auth

Admin sign-in uses its own **admin password** (separate from the app login, which may be Google-only) plus TOTP.

First-time setup: on the server run `npm run admin:setup -- <email>`. It prints a single-use setup code
(`XXXX-XXXX-XXXX-XXXX`, valid for 30 minutes). An owner can also issue one from the panel. In the admin app, open "Set up
admin access", enter email + setup code + a new admin password (at least 12 characters, not containing the email),
then enrol TOTP. After that, sign in with email + admin password + TOTP.

| Method | Path | Body | Response |
|---|---|---|---|
| POST | `/auth/setup` | `{ email, setupCode, password }` | `{ stage: "enroll", pendingToken, secret, otpauthUrl }` |
| POST | `/auth/login` | `{ email, password }` | `{ stage: "totp", pendingToken }`, or `{ stage: "enroll", pendingToken, secret, otpauthUrl }` on an owner's first sign-in with `ADMIN_DEFAULT_PASSWORD` (no setup code needed) |
| POST | `/auth/verify` | `{ pendingToken, code }` | `{ token, expiresAt, admin: Admin, recoveryCodes?: string[] }` (`recoveryCodes` only right after enrolment) |
| POST | `/auth/elevate` | `{ code }` | `{ elevatedUntil }` |
| POST | `/auth/logout` | | `{ ok: true }` |
| GET | `/auth/me` | | `{ admin: Admin, session: { id, createdAt, expiresAt, elevatedUntil, ip } }` |
| GET | `/auth/sessions` | | `{ sessions: [{ id, ip, userAgent, createdAt, lastSeenAt, expiresAt, current }] }` |
| DELETE | `/auth/sessions/:id` | | `{ ok: true }` |

`Admin = { id, name, email, role }`. `code` is a 6-digit TOTP or (in `/auth/verify` only) a recovery code
`xxxx-xxxx-xxxx`. The pending token lasts 5 minutes. Admin sessions expire after 30 minutes idle or 12 hours.
Five failed logins in 15 minutes lock that email and IP for 15 minutes (`429`).

## Dashboard

`GET /stats` →
```json
{
  "totals": { "users", "users7d", "users30d", "bannedUsers", "admins", "conversations", "messages", "messages24h",
              "agents", "knowledgeSources", "memories", "apiKeysActive", "finetuneJobs", "resumeGrades", "attachments" },
  "signups":  [{ "day": "2026-11-01", "count": 3 }],
  "messages": [{ "day": "2026-11-01", "count": 40 }],
  "usage": { "byProvider": [{ "provider", "count", "errors", "avgMs" }], "byStatus": [{ "status", "count" }] },
  "freeTier": { "todayMessages", "todayUsers", "dailyLimit" },
  "topUsers": [{ "id", "name", "email", "messages" }],
  "signInMethods": [{ "provider": "credential | google | github", "users" }]
}
```
`signups` and `messages` always contain 30 days, oldest first, with zero-filled gaps.

## Users

- `GET /users?q=&page=1&pageSize=25&filter=all|banned|admins|unverified` → `{ users: [UserRow], total, page, pageSize }`
  `UserRow = { id, name, email, emailVerified, role, banned, banReason, createdAt, lastActiveAt, agents, conversations, messages }`
- `GET /users/:id` → `{ user: UserRow, profile: { country, website, linkedin, languages, memoryEnabled, chatLockEnabled } | null,
  providerKeys: [{ provider, keyHint, enabled, createdAt }], sessions: [{ id, ipAddress, userAgent, createdAt, expiresAt }],
  accounts: [{ providerId, createdAt }], usage: { last30d, byProvider: [{ provider, count }] }, freeToday }`
- `POST /users/:id/ban` `{ reason }`, `POST /users/:id/unban`, `POST /users/:id/revoke-sessions`,
  `POST /users/:id/reset-free-usage`, `POST /users/:id/verify-email`,
  `POST /users/:id/provider-keys/:provider/toggle` `{ enabled }` → `{ ok: true }`
- `PATCH /users/:id/role` `{ role: "user"|"admin"|"owner" }` **[owner] [elevated]** → `{ ok: true }`
- `POST /users/:id/delete` `{ confirmEmail }` **[elevated]** → `{ ok: true }`
- `POST /users/:id/admin-setup-code` **[owner] [elevated]** → `{ setupCode, expiresAt }`. The user must already be `admin` or
  `owner`; this resets their admin password and TOTP so they set them up again. Show the code once, with a copy button.

You can't ban, demote or delete yourself, or remove the last owner.

## Content (metadata only; message text and keys are never returned)

- `GET /agents?q=&page=&pageSize=` → `{ agents: [{ id, name, description, provider, model, ownerId, ownerEmail, learningEnabled,
  createdAt, updatedAt, knowledgeSources, memories, examples, apiKeys }], total, page, pageSize }`
- `POST /agents/:id/delete` **[elevated]**
- `GET /api-keys?status=active|revoked|all&page=` → `{ keys: [{ id, name, keyPrefix, agentId, agentName, ownerEmail, scopes,
  requestCount, lastUsedAt, expiresAt, revokedAt, createdAt }], total, page, pageSize }`
- `POST /api-keys/:id/revoke`
- `GET /conversations?q=&shared=true&page=` → `{ conversations: [{ id, title, ownerEmail, provider, model, messageCount, shared,
  locked, createdAt, updatedAt }], total, page, pageSize }`
- `POST /conversations/:id/unshare`, `POST /conversations/:id/delete` **[elevated]**
- `GET /finetune-jobs?page=` → `{ jobs: [{ id, agentName, ownerEmail, provider, baseModel, status, fineTunedModel, error,
  exampleCount, createdAt }], total, page, pageSize }`

## Usage

`GET /usage?days=7|30|90` → `{ days, total, errors, avgMs, byDay: [{ day, count, errors }], byProvider: [{ provider, count, errors, avgMs }],
byModel: [{ provider, model, count }], bySource: [{ source, count }] }` (`byDay` is zero-filled; `byModel` has the top 20)

## Settings and system

- `GET /settings` → `{ settings: { maintenanceMode, maintenanceMessage, registrationOpen, freeDailyMessages }, defaults: { freeDailyMessages } }`
  `freeDailyMessages: null` means "use the server default".
- `PUT /settings` (partial body) **[owner] [elevated]** → `{ settings }`
- `GET /system` → `{ env: { appEnv, freeTierGroq, freeGemini, serverOpenAI, workersAI, email, googleSignIn, githubSignIn, ipAllowlist }, defaultAI: { provider: "Groq", model } | null, auth: { cliLoginUrl, googleCallback, githubCallback }, defaults, version, serverTime }`
- `GET /audit?page=&action=&q=` → `{ entries: [{ id, adminEmail, action, targetType, targetId, details, ip, userAgent, createdAt }], total, page, pageSize }`

## Database

- `GET /db/overview` → `{ database: { name, sizeBytes, version }, connections, tables, migrations: [{ id, hash, createdAt }] }`
- `GET /db/tables` → `{ tables: [{ name, rows, totalBytes, indexBytes }] }` (`rows` is an estimate)
- `GET /db/tables/:name?page=1&pageSize=50` → `{ table, columns: [{ name, type, nullable }], rows: [ {col: value} ], total, page, pageSize, redacted: [col] }`
  Secret columns (passwords, tokens, ciphertext, hashes, TOTP secrets) show `"••• redacted"`. Text is cut to 300 characters
  and vectors are omitted.
- `POST /db/query` `{ sql }` **[owner] [elevated]** → `{ columns: [name], rows: [[value]], rowCount, truncated, durationMs }`
  Allows a single `SELECT` / `WITH` / `EXPLAIN` / `SHOW` statement only. It runs in a READ ONLY transaction with a 5-second
  timeout, returns at most 500 rows, and redacts secret columns.
- `POST /db/maintenance` `{ action, days? }` **[elevated]** → `{ ok, affected, message }`.
  `action` is one of `analyze`, `purge_expired_sessions`, `purge_expired_verifications`,
  `purge_usage_logs` (`days` ≥ 7), or `purge_free_usage` (`days` ≥ 2).

## Update emails (Resend)

- `GET /emails/audience` → `{ recipients, configured, from }`. `recipients` counts verified, non-banned users who haven't unsubscribed.
- `POST /emails/broadcast` `{ subject, body, ctaLabel?, ctaUrl?, audience: "test"|"all" }` **[owner] [elevated]** → `{ sent, audience, message }`.
  `test` sends only to you. `body` is plain text: a blank line starts a paragraph, and `- ` lines become bullets.
  Every email has a signed one-click unsubscribe link (`/email/unsubscribe`, RFC 8058). Users can also switch updates off
  in Profile (`GET`/`PUT /v1/email-preferences`). Account and security emails (codes, password reset) are always sent.

Account emails sent automatically: a 6-digit sign-up code for email + password accounts (no session until it's confirmed),
a welcome email after verification (or on first Google sign-in), and password reset.

## Server AI keys (key pool with automatic failover)

The server's own keys for the free tier: `groq`, `gemini`, `openai`. Each provider has a pool of keys tried in priority
order. The key from the environment (`GROQ_API_KEY` / `GEMINI_API_KEY` / `OPENAI_API_KEY`) is always the last fallback.
With auto-switch on, a key that fails with a rate limit (429) or quota/billing error rests for a while (`cooldown`), and
one the provider rejects (401/403) is marked `invalid`. The request is retried on the next key, so users don't see an
error. With auto-switch off, only the active (first) key is used.

`KeyRow = { id, label, keyHint, priority, enabled, status: "active"|"cooldown"|"invalid", cooldownUntil, lastError, lastErrorAt,
lastUsedAt, successCount, failureCount, createdAt, isActive }`. `isActive` marks the key currently serving requests.
Keys are encrypted at rest and never returned, only `keyHint` (`gsk…a1B2`).

- `GET /server-keys` → `{ autoFailover, providers: [{ provider, label, envKey: { configured, keyHint, status, cooldownUntil, lastError, isActive },
  keys: [KeyRow] }] }`. Keys are ordered by priority, active first.
- `POST /server-keys` `{ provider, label, apiKey, makeActive?: boolean }` **[owner] [elevated]** → `{ key: KeyRow }`. The key is
  tested with the provider first; a key that fails the test returns 422 with the provider's reason.
- `POST /server-keys/:id/activate` **[owner]** → `{ ok }`. Moves the key to the top, enables it and clears cooldown/invalid.
- `POST /server-keys/:id/test` → `{ ok, message }`. A live check that also updates the key's status.
- `PATCH /server-keys/:id` `{ label?, enabled? }` **[owner]** → `{ ok }`.
- `DELETE /server-keys/:id` **[owner] [elevated]** → `{ ok }`.
- `PUT /server-keys/settings` `{ autoFailover: boolean }` **[owner] [elevated]** → `{ autoFailover }`.

Every change is written to the audit log (`server_key.*`).
