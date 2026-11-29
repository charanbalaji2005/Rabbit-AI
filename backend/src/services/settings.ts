import { appSettings } from "../db/schema";
import type { DB } from "../db/client";
import type { Env } from "../env";

/** Settings the owner can change at runtime from the admin panel. */
export interface AppSettings {
  maintenanceMode: boolean;
  maintenanceMessage: string;
  registrationOpen: boolean;
  /** null = use FREE_DAILY_MESSAGES from the environment. */
  freeDailyMessages: number | null;
  /** Switch to the next server key automatically when one is rate-limited or out of quota. */
  keyFailover: boolean;
}

export const DEFAULT_SETTINGS: AppSettings = {
  maintenanceMode: false,
  maintenanceMessage: "Rabbit AI is down for maintenance. Please try again soon.",
  registrationOpen: true,
  freeDailyMessages: null,
  keyFailover: true,
};

let cache: { at: number; value: AppSettings } | null = null;
const TTL_MS = 15_000;

export async function getSettings(db: DB): Promise<AppSettings> {
  if (cache && Date.now() - cache.at < TTL_MS) return cache.value;
  let value = { ...DEFAULT_SETTINGS };
  try {
    const rows = await db.select().from(appSettings);
    for (const r of rows) if (r.key in DEFAULT_SETTINGS) (value as Record<string, unknown>)[r.key] = r.value;
  } catch {
    // Table missing (migration not applied yet) or DB hiccup: fall back to defaults.
    value = { ...DEFAULT_SETTINGS };
  }
  cache = { at: Date.now(), value };
  return value;
}

export async function saveSettings(db: DB, patch: Partial<AppSettings>, by: string): Promise<AppSettings> {
  for (const [key, value] of Object.entries(patch)) {
    if (!(key in DEFAULT_SETTINGS) || value === undefined) continue;
    await db.insert(appSettings).values({ key, value, updatedBy: by, updatedAt: new Date() })
      .onConflictDoUpdate({ target: appSettings.key, set: { value, updatedBy: by, updatedAt: new Date() } });
  }
  cache = null;
  return getSettings(db);
}

/** Effective free-tier allowance: the admin override if set, otherwise the environment value. */
export async function freeDailyLimit(db: DB, env: Env): Promise<number> {
  const s = await getSettings(db);
  return s.freeDailyMessages ?? Number(env.FREE_DAILY_MESSAGES ?? 50);
}
