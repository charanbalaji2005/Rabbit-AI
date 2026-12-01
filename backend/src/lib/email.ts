import type { Env } from "../env";

export interface EmailMessage {
  to: string;
  subject: string;
  html: string;
  text?: string;
  headers?: Record<string, string>;
  /** Groups messages in the Resend dashboard (letters, digits, _ and - only). */
  tags?: { name: string; value: string }[];
}

export class EmailError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

const from = (env: Env) => env.EMAIL_FROM?.trim() || (env.SMTP_USER ? `Rabbit AI <${env.SMTP_USER.trim()}>` : "Rabbit AI <onboarding@resend.dev>");

/** SMTP (e.g. Gmail with an App Password) takes priority over Resend when configured. */
export const smtpConfigured = (env: Env) => Boolean(env.SMTP_HOST && env.SMTP_USER && env.SMTP_PASS);

type Transport = { sendMail(o: Record<string, unknown>): Promise<unknown> };
let transport: { key: string; t: Transport } | null = null;

async function smtp(env: Env): Promise<Transport> {
  const key = `${env.SMTP_HOST}|${env.SMTP_PORT}|${env.SMTP_USER}`;
  if (transport?.key === key) return transport.t;
  // Loaded lazily: SMTP needs Node sockets (Render/VPS), not available on Cloudflare Workers.
  const nodemailer = (await import("nodemailer")).default;
  const port = Number(env.SMTP_PORT ?? 465);
  const t = nodemailer.createTransport({
    host: env.SMTP_HOST, port, secure: port === 465,
    auth: { user: env.SMTP_USER!.trim(), pass: env.SMTP_PASS!.replace(/\s+/g, "") },
    pool: true, maxConnections: 3, connectionTimeout: 8_000, greetingTimeout: 6_000, socketTimeout: 12_000,
  });
  transport = { key, t };
  return t;
}

/**
 * Opens and authenticates the SMTP connection ahead of time (called at server start), so the first
 * code email doesn't pay the ~3-4 s TLS + login handshake. Never throws: failures are only logged.
 */
export async function warmUpEmail(env: Env): Promise<void> {
  if (!smtpConfigured(env)) return;
  const started = Date.now();
  try {
    const t = (await smtp(env)) as Transport & { verify?: () => Promise<unknown> };
    await t.verify?.();
    console.log(`email: SMTP ready (${Date.now() - started} ms)`);
  } catch (e) {
    console.error("email: SMTP warm-up failed", e instanceof Error ? e.message : e);
  }
}

async function viaSmtp(env: Env, m: EmailMessage) {
  try {
    await (await smtp(env)).sendMail({ from: from(env), to: m.to, subject: m.subject, html: m.html, ...(m.text ? { text: m.text } : {}), ...(m.headers ? { headers: m.headers } : {}) });
  } catch (e) {
    const err = e as Error & { code?: string; responseCode?: number };
    // Gmail: 535 = wrong user/app password; ETIMEDOUT/ECONNECTION = the host blocks SMTP ports.
    const status = err.responseCode === 535 || err.code === "EAUTH" ? 401 : err.code === "ETIMEDOUT" || err.code === "ECONNECTION" || err.code === "ESOCKET" ? 504 : 502;
    throw new EmailError(status, `SMTP ${err.code ?? ""} ${err.responseCode ?? ""}: ${err.message}`.replace(/\s+/g, " ").trim().slice(0, 300));
  }
}

async function resend(env: Env, path: string, body: unknown, idempotencyKey?: string) {
  const res = await fetch(`https://api.resend.com${path}`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${env.RESEND_API_KEY}`,
      "Content-Type": "application/json",
      ...(idempotencyKey ? { "Idempotency-Key": idempotencyKey } : {}),
    },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(15_000),
  });
  if (!res.ok) {
    // Resend explains problems such as an unverified domain or the test-sender restriction.
    const detail = await res.json().then((j) => (j as { message?: string }).message).catch(() => undefined);
    throw new EmailError(res.status, `Email provider returned ${res.status}${detail ? `: ${detail}` : ""}`);
  }
  return res.json() as Promise<unknown>;
}

const payload = (env: Env, m: EmailMessage) => ({
  from: from(env), to: [m.to], subject: m.subject, html: m.html, ...(m.text ? { text: m.text } : {}),
  ...(m.headers ? { headers: m.headers } : {}), ...(m.tags ? { tags: m.tags } : {}),
});

type Provider = { name: "smtp" | "resend"; send: () => Promise<unknown> };

/** Providers to try, best first: SMTP (reaches anyone), then Resend as the fallback. */
function providers(env: Env, m: EmailMessage, idempotencyKey?: string): Provider[] {
  const list: Provider[] = [];
  if (smtpConfigured(env)) list.push({ name: "smtp", send: () => viaSmtp(env, m) });
  if (env.RESEND_API_KEY) list.push({ name: "resend", send: () => resend(env, "/emails", payload(env, m), idempotencyKey) });
  return list;
}

/** Errors worth one quick retry on the same provider (timeouts, dropped connections, provider 5xx, 429). */
export const isTransient = (e: unknown) => e instanceof EmailError && (e.status === 504 || e.status === 429 || e.status >= 500);

const ATTEMPT_DEADLINE_MS = 12_000;
const RETRY_DELAY_MS = 1_200;

function withDeadline<T>(p: Promise<T>, ms: number, name: string): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<never>((_, reject) => {
    timer = setTimeout(() => reject(new EmailError(504, `${name} took longer than ${ms / 1000}s`)), ms);
  });
  return Promise.race([p, timeout]).finally(() => clearTimeout(timer));
}

export interface DeliveryResult {
  provider: "smtp" | "resend" | "dev";
  ms: number;
  attempts: number;
}

/**
 * Sends one email quickly and reliably. Each attempt has a 12 s deadline; a transient failure gets
 * one retry after 1.2 s; then the next provider is tried. Worst case is about half a minute, and a
 * code email normally leaves within a couple of seconds. Throws the last error if nothing worked.
 */
export async function deliver(env: Env, m: EmailMessage, idempotencyKey?: string, opts: { sleep?: (ms: number) => Promise<void>; list?: Provider[] } = {}): Promise<DeliveryResult> {
  const started = Date.now();
  const list = opts.list ?? providers(env, m, idempotencyKey);
  if (!list.length) {
    if (env.APP_ENV === "development") {
      console.log(`[dev email] to=${m.to} subject=${m.subject}\n${m.text ?? m.html}`);
      return { provider: "dev", ms: 0, attempts: 0 };
    }
    throw new EmailError(503, "Email delivery is not configured (set SMTP_* or RESEND_API_KEY)");
  }
  const sleep = opts.sleep ?? ((ms: number) => new Promise<void>((r) => setTimeout(r, ms)));
  let attempts = 0;
  let last: unknown;
  for (const p of list) {
    for (let attempt = 0; attempt < 2; attempt++) {
      attempts++;
      try {
        await withDeadline(p.send(), ATTEMPT_DEADLINE_MS, p.name);
        const result = { provider: p.name, ms: Date.now() - started, attempts };
        if (attempts > 1 || result.ms > 5_000) console.warn(`email: delivered via ${p.name} after ${attempts} attempts in ${result.ms} ms`);
        return result;
      } catch (e) {
        last = e;
        console.warn(`email: ${p.name} attempt ${attempt + 1} failed: ${e instanceof Error ? e.message.slice(0, 160) : e}`);
        if (!isTransient(e)) break; // e.g. wrong password or a refused recipient: go straight to the next provider
        if (attempt === 0) await sleep(RETRY_DELAY_MS);
      }
    }
  }
  throw last;
}

export async function sendMail(env: Env, m: EmailMessage, idempotencyKey?: string) {
  await deliver(env, m, idempotencyKey);
}

/** Up to 100 messages per call (Resend batch API). Returns how many were accepted. */
export async function sendMailBatch(env: Env, messages: EmailMessage[]): Promise<number> {
  if (!messages.length) return 0;
  if (smtpConfigured(env)) {
    // One message at a time over the pooled connection (Gmail allows ~500 recipients a day).
    for (const m of messages) await viaSmtp(env, m);
    return messages.length;
  }
  if (!env.RESEND_API_KEY) throw new EmailError(503, "Email delivery is not configured (RESEND_API_KEY)");
  let sent = 0;
  for (let i = 0; i < messages.length; i += 100) {
    const chunk = messages.slice(i, i + 100);
    await resend(env, "/emails/batch", chunk.map((m) => payload(env, m)));
    sent += chunk.length;
  }
  return sent;
}

/** Kept for existing callers (password reset). */
export async function sendEmail(env: Env, to: string, subject: string, html: string) {
  await sendMail(env, { to, subject, html });
}
