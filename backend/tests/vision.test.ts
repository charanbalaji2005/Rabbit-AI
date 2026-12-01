import { describe, expect, it } from "vitest";
import { formatFiles } from "../src/routes/chat";
import { supportsVision } from "../src/services/vision";

describe("image understanding", () => {
  it("knows which models can see images", () => {
    expect(supportsVision("free", "openai/gpt-oss-120b")).toBe(false); // the default Groq model
    expect(supportsVision("free-gemini", "gemini-2.5-flash")).toBe(true);
    expect(supportsVision("anthropic", "claude-sonnet-5-5")).toBe(true);
    expect(supportsVision("openai", "gpt-4.1-mini")).toBe(true);
    expect(supportsVision("deepseek", "deepseek-chat")).toBe(false);
    expect(supportsVision("groq", "meta-llama/llama-4-scout-17b-16e-instruct")).toBe(true);
  });

  it("sends pixels to vision models and the description to text-only models", () => {
    const row = {
      id: "i1", userId: "u", conversationId: null, messageId: null, name: "invoice.png", mime: "image/png", size: 10, kind: "image",
      status: "ready", error: null, text: "Invoice #4821. Total due Rs 4,097.", imageData: "AAAA", meta: {}, createdAt: new Date(),
    };
    const vision = formatFiles([row], "total?", new Set(["i1"]), true);
    expect(vision.images).toHaveLength(1);
    const textOnly = formatFiles([row], "total?", new Set(["i1"]), false);
    expect(textOnly.images).toHaveLength(0);
    expect(textOnly.text).toContain('<file name="invoice.png" type="image">');
    expect(textOnly.text).toContain("Total due Rs 4,097");
  });
});
