// ~/.rabbit-ai/config.json — server, account session, defaults, and the legacy agent key.
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { env } from "node:process";

export const CONFIG_DIR = join(homedir(), ".rabbit-ai");
export const CONFIG = join(CONFIG_DIR, "config.json");
export const DEFAULT_SERVER = "https://rabbit-ai-api.onrender.com";

export function load() {
  let file = {};
  try {
    if (existsSync(CONFIG)) file = JSON.parse(readFileSync(CONFIG, "utf8"));
  } catch { /* corrupt file: start fresh */ }
  // v1 configs stored the public API URL as `base` (…/api/v1) with an agent key.
  if (file.base && !file.server) file.server = file.base.replace(/\/api\/v1\/?$/, "");
  return file;
}

export function save(patch) {
  const next = { ...load(), ...patch };
  delete next.base;
  for (const k of Object.keys(next)) if (next[k] === undefined) delete next[k];
  mkdirSync(CONFIG_DIR, { recursive: true, mode: 0o700 });
  writeFileSync(CONFIG, JSON.stringify(next, null, 2), { mode: 0o600 });
  return next;
}

export const server = () => (env.RABBIT_SERVER ?? load().server ?? DEFAULT_SERVER).replace(/\/+$/, "");
export const sessionToken = () => env.RABBIT_TOKEN ?? load().session?.token;
export const agentKey = () => env.RABBIT_API_KEY ?? load().key;
