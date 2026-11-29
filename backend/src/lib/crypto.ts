const enc = new TextEncoder();
const dec = new TextDecoder();

export function toBase64(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s);
}

export function fromBase64(b64: string): Uint8Array {
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

const keyCache = new Map<string, Promise<CryptoKey>>();

function vaultKey(secretB64: string): Promise<CryptoKey> {
  let key = keyCache.get(secretB64);
  if (!key) {
    const raw = fromBase64(secretB64);
    if (raw.length !== 32) throw new Error("KEY_ENCRYPTION_SECRET must be base64 of exactly 32 bytes");
    key = crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt", "decrypt"]);
    keyCache.set(secretB64, key);
  }
  return key;
}

/**
 * AES-256-GCM. The additional data binds a ciphertext to its owner and provider,
 * so a row copied to another user or provider fails to decrypt.
 */
export async function encryptSecret(plain: string, secretB64: string, aad: string) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = await crypto.subtle.encrypt(
    { name: "AES-GCM", iv, additionalData: enc.encode(aad) },
    await vaultKey(secretB64),
    enc.encode(plain),
  );
  return { ciphertext: toBase64(new Uint8Array(ct)), iv: toBase64(iv) };
}

export async function decryptSecret(ciphertext: string, iv: string, secretB64: string, aad: string) {
  const pt = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: fromBase64(iv), additionalData: enc.encode(aad) },
    await vaultKey(secretB64),
    fromBase64(ciphertext),
  );
  return dec.decode(pt);
}

export async function sha256Hex(input: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", enc.encode(input));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export function randomToken(bytes = 24): string {
  return toBase64(crypto.getRandomValues(new Uint8Array(bytes)))
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function keyHint(key: string): string {
  const k = key.trim();
  return k.length <= 8 ? "••••" : `${k.slice(0, 3)}…${k.slice(-4)}`;
}
