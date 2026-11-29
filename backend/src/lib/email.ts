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
    pool: true, maxConnections: 3, connectionTimeout: 15_000, greetingTimeout: 10_000, socketTimeout: 20_000,
  });
  transport = { key, t };
  return t;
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

export async function sendMail(env: Env, m: EmailMessage, idempotencyKey?: string) {
  if (smtpConfigured(env)) return viaSmtp(env, m);
  if (!env.RESEND_API_KEY) {
    if (env.APP_ENV === "development") {
      console.log(`[dev email] to=${m.to} subject=${m.subject}\n${m.text ?? m.html}`);
      return;
    }
    throw new EmailError(503, "Email delivery is not configured (RESEND_API_KEY)");
  }
  await resend(env, "/emails", payload(env, m), idempotencyKey);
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
