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

const from = (env: Env) => env.EMAIL_FROM?.trim() || "Rabbit AI <onboarding@resend.dev>";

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
