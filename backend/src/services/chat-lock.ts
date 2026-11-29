import { fromBase64, toBase64 } from "../lib/crypto";

const enc = new TextEncoder();
const ITER = 20_000;

/** PBKDF2-SHA256 PIN hash. The real protection is attempt limiting (see routes/lock.ts). */
export async function hashPin(pin: string, saltB64?: string) {
  const salt = saltB64 ? fromBase64(saltB64) : crypto.getRandomValues(new Uint8Array(16));
  const key = await crypto.subtle.importKey("raw", enc.encode(pin), "PBKDF2", false, ["deriveBits"]);
  const bits = await crypto.subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", salt, iterations: ITER }, key, 256);
  return { hash: toBase64(new Uint8Array(bits)), salt: toBase64(salt) };
}

export function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

async function hmac(secret: string, data: string) {
  const key = await crypto.subtle.importKey("raw", enc.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return toBase64(new Uint8Array(await crypto.subtle.sign("HMAC", key, enc.encode(data)))).replace(/[+/=]/g, (c) => ({ "+": "-", "/": "_", "=": "" })[c]!);
}

/** Short-lived unlock token bound to the user: "<expiryMs>.<hmac>". */
export async function issueUnlockToken(secret: string, userId: string, ttlMs = 15 * 60_000) {
  const exp = Date.now() + ttlMs;
  return { token: `${exp}.${await hmac(secret, `chatlock:${userId}:${exp}`)}`, expiresAt: new Date(exp).toISOString() };
}

export async function verifyUnlockToken(secret: string, userId: string, token: string | undefined | null): Promise<boolean> {
  if (!token) return false;
  const [expStr, sig] = token.split(".");
  const exp = Number(expStr);
  if (!sig || !Number.isFinite(exp) || exp < Date.now()) return false;
  return safeEqual(sig, await hmac(secret, `chatlock:${userId}:${exp}`));
}
