/**
 * Remembers whether the last sign-up code email to an address was accepted by the provider.
 * Better Auth sends codes in the background and swallows errors, so without this a user whose
 * email can't be delivered would wait for a code forever. Kept in memory for 15 minutes only.
 */
import { EmailError } from "./email";

interface Delivery {
  ok: boolean;
  reason?: string;
  at: number;
}

const TTL_MS = 15 * 60_000;
const recent = new Map<string, Delivery>();

function prune() {
  const cutoff = Date.now() - TTL_MS;
  for (const [k, v] of recent) if (v.at < cutoff) recent.delete(k);
}

/** Turns a provider error into something a user can act on. */
export function friendlyReason(e: unknown): string {
  const msg = e instanceof Error ? e.message : String(e);
  if (/only send testing emails|verify a domain|testing emails to your own/i.test(msg)) {
    return "Rabbit AI can’t email this address yet: email sending is still in test mode. Sign up with Google or GitHub, or ask the admin to verify your account.";
  }
  if (e instanceof EmailError && e.status === 401) return "The server’s email login was rejected. Ask the admin to check the email settings, or sign up with Google.";
  if (e instanceof EmailError && e.status === 504) return "The server couldn’t reach its email provider. Try “Resend code” in a minute, or sign up with Google.";
  if (e instanceof EmailError && e.status === 503) return "Email isn’t set up on this server yet. Sign up with Google instead.";
  if (/invalid.*(to|recipient)|not a valid email/i.test(msg)) return "That email address looks invalid. Check it and sign up again.";
  return "We couldn’t send the code right now. Try “Resend code” in a minute, or sign up with Google.";
}

export function recordDelivery(email: string, result: { ok: true } | { ok: false; error: unknown }) {
  prune();
  recent.set(email.toLowerCase(), result.ok ? { ok: true, at: Date.now() } : { ok: false, reason: friendlyReason(result.error), at: Date.now() });
}

export function deliveryStatus(email: string): { status: "sent" | "failed" | "unknown"; reason?: string } {
  prune();
  const d = recent.get(email.toLowerCase());
  if (!d) return { status: "unknown" };
  return d.ok ? { status: "sent" } : { status: "failed", reason: d.reason };
}
