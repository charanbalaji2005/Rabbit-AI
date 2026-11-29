import { and, eq } from "drizzle-orm";
import type { DB } from "../db/client";
import { providerKeys } from "../db/schema";
import type { Env } from "../env";
import { decryptSecret } from "../lib/crypto";
import { HttpError } from "../lib/errors";
import type { Credentials } from "../providers/types";
import { POOL_OF, hasServerKey } from "./key-pool";

export const vaultAad = (userId: string, provider: string) => `nexora:v1:${userId}:${provider}`;

/** Decrypts the user's key for a provider in memory, only for the duration of a request. */
export async function resolveCredentials(db: DB, env: Env, userId: string, provider: string): Promise<Credentials> {
  if (provider === "nexora") return { apiKey: "" };
  const pool = POOL_OF[provider];
  if (pool) {
    // The pooled adapter picks the actual key per request (with failover); nothing to resolve here.
    if (!(await hasServerKey(env, pool))) throw new HttpError(503, "This free model isn't enabled on this server. Add your own key in Provider keys.");
    return { apiKey: "server-pool" };
  }
  const [row] = await db.select().from(providerKeys)
    .where(and(eq(providerKeys.userId, userId), eq(providerKeys.provider, provider))).limit(1);
  if (!row) throw new HttpError(422, `Add your ${provider} API key in Provider keys to use this model.`);
  if (!row.enabled) throw new HttpError(422, `Your ${provider} key is turned off. Turn it on in Provider keys.`);
  const apiKey = await decryptSecret(row.ciphertext, row.iv, env.KEY_ENCRYPTION_SECRET, vaultAad(userId, provider));
  return { apiKey, baseUrl: row.baseUrl ?? undefined };
}
