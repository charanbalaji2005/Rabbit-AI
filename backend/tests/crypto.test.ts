import { describe, expect, it } from "vitest";
import { decryptSecret, encryptSecret, keyHint, sha256Hex, toBase64 } from "../src/lib/crypto";

const secret = toBase64(new Uint8Array(32).fill(7));

describe("BYOK vault", () => {
  it("round-trips a key", async () => {
    const { ciphertext, iv } = await encryptSecret("sk-test-123456", secret, "u1:openai");
    expect(ciphertext).not.toContain("sk-test");
    expect(await decryptSecret(ciphertext, iv, secret, "u1:openai")).toBe("sk-test-123456");
  });
  it("refuses to decrypt for another user (AAD binding)", async () => {
    const { ciphertext, iv } = await encryptSecret("sk-test-123456", secret, "u1:openai");
    await expect(decryptSecret(ciphertext, iv, secret, "u2:openai")).rejects.toBeTruthy();
  });
  it("rejects a vault secret of the wrong length", async () => {
    await expect(encryptSecret("x", toBase64(new Uint8Array(16)), "a")).rejects.toThrow(/32 bytes/);
  });
  it("hints without revealing the key", () => {
    expect(keyHint("sk-abcdefghijklmnop")).toBe("sk-…mnop");
  });
  it("hashes deterministically", async () => {
    expect(await sha256Hex("abc")).toBe("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
  });
});
