import { eq, sql } from "drizzle-orm";
import type { DB } from "../db/client";
import { profiles } from "../db/schema";
import { safeEqual } from "../lib/admin-security";
import { toBase64 } from "../lib/crypto";

const enc = new TextEncoder();

/** Signed, non-expiring token so an unsubscribe link only works for the user it was sent to. */
export async function unsubscribeToken(secret: string, userId: string): Promise<string> {
  const key = await crypto.subtle.importKey("raw", enc.encode(`rabbit-unsubscribe:${secret}`), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = new Uint8Array(await crypto.subtle.sign("HMAC", key, enc.encode(userId)));
  return toBase64(sig).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export async function checkUnsubscribeToken(secret: string, userId: string, token: string): Promise<boolean> {
  return safeEqual(await unsubscribeToken(secret, userId), token);
}

export async function unsubscribeUrl(baseUrl: string, secret: string, userId: string) {
  return `${baseUrl.replace(/\/+$/, "")}/email/unsubscribe?u=${encodeURIComponent(userId)}&t=${await unsubscribeToken(secret, userId)}`;
}

/** Product-update emails are on by default; this flips the preference stored in profiles.preferences. */
export async function setEmailUpdates(db: DB, userId: string, enabled: boolean) {
  await db.insert(profiles).values({ userId, preferences: { emailUpdates: enabled } })
    .onConflictDoUpdate({ target: profiles.userId, set: { preferences: sql`coalesce(${profiles.preferences}, '{}'::jsonb) || ${JSON.stringify({ emailUpdates: enabled })}::jsonb` } });
}

export async function emailUpdatesEnabled(db: DB, userId: string): Promise<boolean> {
  const [p] = await db.select({ prefs: profiles.preferences }).from(profiles).where(eq(profiles.userId, userId)).limit(1);
  return (p?.prefs as { emailUpdates?: boolean } | undefined)?.emailUpdates !== false;
}
