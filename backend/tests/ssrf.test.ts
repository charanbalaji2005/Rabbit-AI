import { describe, expect, it } from "vitest";
import { validateProviderUrl } from "../src/lib/ssrf";

describe("validateProviderUrl", () => {
  it("accepts public https endpoints", () => {
    expect(validateProviderUrl("https://api.together.xyz/v1/")).toBe("https://api.together.xyz/v1");
  });
  it.each([
    "http://api.example.com/v1",
    "https://localhost:11434/v1",
    "https://127.0.0.1/v1",
    "https://10.0.0.5/v1",
    "https://169.254.169.254/latest",
    "https://192.168.1.10/v1",
    "https://[::1]/v1",
    "https://user:pass@api.example.com",
    "https://metadata.google.internal/",
    "not a url",
  ])("rejects %s", (url) => {
    expect(() => validateProviderUrl(url)).toThrow();
  });
});
