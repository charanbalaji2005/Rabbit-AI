/**
 * Security primitives for the admin panel (WebCrypto only, so they run on Workers and Node):
 * TOTP (RFC 6238), PBKDF2 admin passwords, HMAC-signed pending tokens, setup/recovery codes,
 * constant-time comparison, the read-only SQL guard and secret-column redaction.
 */
import { fromBase64, sha256Hex, toBase64 } from "./crypto";

const enc = new TextEncoder();

/* ---------- constant time ---------- */

export function safeEqual(a: string, b: string): boolean {
  const x = enc.encode(a);
  const y = enc.encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

/* ---------- base32 (RFC 4648, no padding) ---------- */

const B32 = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";

export function base32Encode(bytes: Uint8Array): string {
  let bits = 0, value = 0, out = "";
  for (const b of bytes) {
    value = (value << 8) | b;
    bits += 8;
    while (bits >= 5) {
      out += B32[(value >>> (bits - 5)) & 31];
      bits -= 5;
    }
  }
  if (bits > 0) out += B32[(value << (5 - bits)) & 31];
  return out;
}

export function base32Decode(s: string): Uint8Array {
  const clean = s.toUpperCase().replace(/[^A-Z2-7]/g, "");
  let bits = 0, value = 0;
  const out: number[] = [];
  for (const ch of clean) {
    value = (value << 5) | B32.indexOf(ch);
    bits += 5;
    if (bits >= 8) {
      out.push((value >>> (bits - 8)) & 255);
      bits -= 8;
    }
  }
  return new Uint8Array(out);
}

/* ---------- TOTP (RFC 6238, SHA-1, 6 digits, 30 s) ---------- */

export const TOTP_STEP = 30;

export function newTotpSecret(): string {
  return base32Encode(crypto.getRandomValues(new Uint8Array(20)));
}

export async function hotp(secret: Uint8Array, counter: number, digits = 6): Promise<string> {
  const key = await crypto.subtle.importKey("raw", secret, { name: "HMAC", hash: "SHA-1" }, false, ["sign"]);
  const msg = new Uint8Array(8);
  let c = counter;
  for (let i = 7; i >= 0; i--) {
    msg[i] = c & 0xff;
    c = Math.floor(c / 256);
  }
  const h = new Uint8Array(await crypto.subtle.sign("HMAC", key, msg));
  const o = h[h.length - 1]! & 0xf;
  const bin = ((h[o]! & 0x7f) << 24) | (h[o + 1]! << 16) | (h[o + 2]! << 8) | h[o + 3]!;
  return String(bin % 10 ** digits).padStart(digits, "0");
}

/**
 * Checks a code against the current step ±1 (clock drift). Returns the matching step, or null.
 * Steps at or before [lastStep] are rejected, so a code can't be replayed.
 */
export async function verifyTotp(secretB32: string, code: string, lastStep: number, nowMs = Date.now()): Promise<number | null> {
  const c = code.replace(/\s/g, "");
  if (!/^\d{6}$/.test(c)) return null;
  const secret = base32Decode(secretB32);
  const now = Math.floor(nowMs / 1000 / TOTP_STEP);
  let match: number | null = null;
  for (const step of [now - 1, now, now + 1]) {
    // Always compute all three so timing doesn't reveal which matched.
    if (safeEqual(await hotp(secret, step), c) && step > lastStep) match = step;
  }
  return match;
}

export function otpauthUrl(secretB32: string, email: string, issuer = "Rabbit AI Admin"): string {
  const label = encodeURIComponent(`${issuer}:${email}`);
  return `otpauth://totp/${label}?secret=${secretB32}&issuer=${encodeURIComponent(issuer)}&algorithm=SHA1&digits=6&period=${TOTP_STEP}`;
}

/* ---------- admin password (PBKDF2-SHA256) ---------- */

const PBKDF2_ITER = 210_000;

async function pbkdf2(password: string, salt: Uint8Array, iterations: number): Promise<Uint8Array> {
  const key = await crypto.subtle.importKey("raw", enc.encode(password), "PBKDF2", false, ["deriveBits"]);
  return new Uint8Array(await crypto.subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", salt, iterations }, key, 256));
}

export async function hashAdminPassword(password: string): Promise<string> {
  const salt = crypto.getRandomValues(new Uint8Array(16));
  const hash = await pbkdf2(password, salt, PBKDF2_ITER);
  return `pbkdf2$${PBKDF2_ITER}$${toBase64(salt)}$${toBase64(hash)}`;
}

export async function verifyAdminPassword(password: string, stored: string | null | undefined): Promise<boolean> {
  // A missing hash still costs the same work, so timing doesn't reveal whether an account exists.
  const [scheme, iter, saltB64, hashB64] = (stored ?? `pbkdf2$${PBKDF2_ITER}$AAAAAAAAAAAAAAAAAAAAAA==$`).split("$");
  if (scheme !== "pbkdf2" || !iter || !saltB64) return false;
  const got = toBase64(await pbkdf2(password, fromBase64(saltB64), Number(iter)));
  return Boolean(stored) && safeEqual(got, hashB64 ?? "");
}

/** Admin password policy. Returns an error message, or null when acceptable. */
export function adminPasswordProblem(password: string, email: string): string | null {
  if (password.length < 12) return "Use at least 12 characters.";
  if (password.length > 200) return "Use at most 200 characters.";
  const local = email.split("@")[0]!.toLowerCase();
  if (local.length >= 4 && password.toLowerCase().includes(local)) return "Don't include your email in the password.";
  const classes = [/[a-z]/, /[A-Z]/, /\d/, /[^A-Za-z0-9]/].filter((r) => r.test(password)).length;
  if (classes < 3) return "Mix at least three of: lowercase, uppercase, numbers, symbols.";
  if (/^(.)\1+$/.test(password) || /(password|admin|rabbit|qwerty|123456)/i.test(password)) return "That password is too easy to guess.";
  return null;
}

/* ---------- setup and recovery codes ---------- */

const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // no 0/O/1/I

export function randomCode(groups: number, size = 4, alphabet = CODE_ALPHABET): string {
  const bytes = crypto.getRandomValues(new Uint8Array(groups * size));
  const chars = [...bytes].map((b) => alphabet[b % alphabet.length]);
  const out: string[] = [];
  for (let g = 0; g < groups; g++) out.push(chars.slice(g * size, g * size + size).join(""));
  return out.join("-");
}

export const normalizeCode = (c: string) => c.toUpperCase().replace(/[^A-Z0-9]/g, "");
export const hashCode = (c: string) => sha256Hex(`rabbit-admin-code:${normalizeCode(c)}`);

export const newSetupCode = () => randomCode(4); // XXXX-XXXX-XXXX-XXXX
export const newRecoveryCodes = (n = 8) => Array.from({ length: n }, () => randomCode(3, 4, "abcdefghjkmnpqrstuvwxyz23456789"));

/* ---------- HMAC-signed pending tokens (between password and TOTP) ---------- */

export interface PendingPayload {
  uid: string;
  stage: "totp" | "enroll";
  ua: string;
  exp: number;
  n: string;
}

const b64url = (b: Uint8Array) => toBase64(b).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const fromB64url = (s: string) => fromBase64(s.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - (s.length % 4)) % 4));

async function hmacKey(secret: string) {
  return crypto.subtle.importKey("raw", enc.encode(`rabbit-admin-pending:${secret}`), { name: "HMAC", hash: "SHA-256" }, false, ["sign", "verify"]);
}

export async function signPending(p: Omit<PendingPayload, "n" | "exp">, secret: string, ttlSec = 300): Promise<string> {
  const payload: PendingPayload = { ...p, exp: Math.floor(Date.now() / 1000) + ttlSec, n: b64url(crypto.getRandomValues(new Uint8Array(9))) };
  const body = b64url(enc.encode(JSON.stringify(payload)));
  const sig = new Uint8Array(await crypto.subtle.sign("HMAC", await hmacKey(secret), enc.encode(body)));
  return `${body}.${b64url(sig)}`;
}

export async function readPending(token: string, secret: string): Promise<PendingPayload | null> {
  const [body, sig] = token.split(".");
  if (!body || !sig) return null;
  let ok = false;
  try {
    ok = await crypto.subtle.verify("HMAC", await hmacKey(secret), fromB64url(sig), enc.encode(body));
  } catch {
    return null;
  }
  if (!ok) return null;
  try {
    const p = JSON.parse(new TextDecoder().decode(fromB64url(body))) as PendingPayload;
    return p.exp > Date.now() / 1000 ? p : null;
  } catch {
    return null;
  }
}

/* ---------- read-only SQL console guard ---------- */

const BLOCKED = [
  /\b(insert|update|delete|merge|upsert|truncate|drop|alter|create|grant|revoke|comment|vacuum|reindex|cluster|copy|call|do|lock|listen|notify|prepare|execute|deallocate|discard|reset|refresh|security|import)\b/i,
  /\bset\s+(?!local\b)/i,
  /\bpg_(read|ls|stat_file|sleep|terminate|cancel|reload|rotate|promote|switch|write|file)\w*/i,
  /\b(lo_\w+|dblink\w*|set_config|current_setting|query_to_xml|pg_logical\w*|txid_\w+)\b/i,
  /\binto\b/i, // SELECT ... INTO creates a table
  /\bfor\s+(update|share|no\s+key|key)\b/i,
];

/** Returns an error message, or null when the statement is a single read-only query we allow. */
export function sqlProblem(input: string): string | null {
  const sql = input.trim().replace(/;\s*$/, "");
  if (!sql) return "Enter a query.";
  if (sql.length > 10_000) return "Query is too long (10,000 characters max).";
  // Strip string literals and comments before inspecting keywords.
  const bare = sql
    .replace(/'(?:[^']|'')*'/g, "''")
    .replace(/"(?:[^"]|"")*"/g, '""')
    .replace(/--[^\n]*/g, " ")
    .replace(/\/\*[\s\S]*?\*\//g, " ")
    .replace(/\$\$[\s\S]*?\$\$/g, "''");
  if (bare.includes(";")) return "Run one statement at a time.";
  if (/\$\w*\$/.test(bare)) return "Dollar-quoted strings aren't allowed.";
  if (!/^\s*(select|with|explain|show|table|values)\b/i.test(bare)) return "Only SELECT, WITH, EXPLAIN, SHOW, TABLE and VALUES are allowed. The console is read-only.";
  if (/^\s*explain\b[^]*\banalyze\b/i.test(bare)) return "EXPLAIN ANALYZE runs the query; use plain EXPLAIN.";
  for (const r of BLOCKED) if (r.test(bare)) return "That statement could change data or reach outside the database, so it's blocked.";
  // Secret columns can't be named at all, so aliasing them (password AS x) can't slip past redaction.
  // Scan identifiers with string literals and comments removed but quoted identifiers kept ("password").
  const withIdents = sql
    .replace(/'(?:[^']|'')*'/g, "''")
    .replace(/--[^\n]*/g, " ")
    .replace(/\/\*[\s\S]*?\*\//g, " ");
  const idents = withIdents.match(/"(?:[^"]|"")*"|[A-Za-z_][A-Za-z0-9_$]*/g) ?? [];
  const named = idents.map((t) => t.replace(/^"|"$/g, "").replace(/""/g, '"')).find((t) => isSecretColumn(t));
  if (named) return `Secret columns like "${named}" can't be queried. Use SELECT * (secrets are redacted) or pick other columns.`;
  // Whole-row and text conversions could smuggle secret values out under an innocent column name.
  if (WHOLE_ROW.test(bare)) return "Row-to-text/JSON conversions and text casts aren't allowed in the console (they could expose redacted columns).";
  return null;
}

const WHOLE_ROW = /\b(row_to_json|to_json|to_jsonb|json_agg|jsonb_agg|json_object_agg|jsonb_object_agg|array_agg|string_agg|hstore|format|concat|concat_ws|row|xmlelement|xmlforest|xmlagg|table_to_xml|cursor_to_xml|query_to_xml\w*|jsonb_populate\w*|json_populate\w*|encode|decode|convert_\w+|md5|sha\d+|digest)\s*\(|::\s*(text|varchar|character|char|json|jsonb|bytea|name|xml|record)\b|\bcast\s*\([^)]*\bas\s+(text|varchar|character|char|json|jsonb|bytea|name|xml|record)\b/i;

/**
 * Result columns whose type is a table row type, record or array of records (OID ≥ 16384, 2249, 2287)
 * can carry a whole row, so their values are redacted regardless of the column name.
 */
export function isRowTypedColumn(dataTypeId: number | undefined): boolean {
  return dataTypeId === 2249 || dataTypeId === 2287 || (dataTypeId ?? 0) >= 16384;
}

/** JSON/text values that look like they contain secret keys are redacted too. */
export function looksSecret(value: unknown): boolean {
  if (typeof value !== "string" && (typeof value !== "object" || value === null)) return false;
  const s = typeof value === "string" ? value : JSON.stringify(value);
  return /"(password|token|access_token|refresh_token|id_token|ciphertext|secret\w*|key_hash|token_hash|password_hash|chat_lock_hash|chat_lock_salt|recovery_hashes)"\s*:/i.test(s);
}

/* ---------- redaction ---------- */

const SECRET_COLUMN = /(password|passwd|secret|token|ciphertext|cipher|_iv$|^iv$|hash|salt|^value$|private|credential|recovery|otp|api_key$)/i;
export const isSecretColumn = (name: string) => SECRET_COLUMN.test(name);
export const REDACTED = "••• redacted";

/** Makes a DB value safe and compact for display: secrets redacted, text cut, vectors and blobs hidden. */
export function displayValue(column: string, value: unknown, max = 300): unknown {
  if (value === null || value === undefined) return null;
  if (isSecretColumn(column)) return REDACTED;
  if (/^(embedding|tsv|image_data|avatar_data)$/i.test(column)) return `[${column} hidden]`;
  if (value instanceof Date) return value.toISOString();
  if (typeof value === "string") return value.length > max ? `${value.slice(0, max)}…` : value;
  if (typeof value === "number" || typeof value === "boolean") return value;
  if (typeof value === "bigint") return value.toString();
  const json = JSON.stringify(value);
  return json.length > max ? `${json.slice(0, max)}…` : value;
}

/* ---------- client IP ---------- */

/**
 * Client IP from headers the proxy sets itself (Cloudflare in front of Render/Workers). The first
 * X-Forwarded-For entry is deliberately not used: a client can put any address there, which would
 * let it dodge the login lockout or slip past ADMIN_IP_ALLOWLIST.
 */
export function clientIp(headers: Headers): string {
  return headers.get("cf-connecting-ip")?.trim() || headers.get("true-client-ip")?.trim() || headers.get("x-real-ip")?.trim() || "unknown";
}
