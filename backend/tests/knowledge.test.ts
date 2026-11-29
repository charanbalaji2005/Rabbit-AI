import { describe, expect, it } from "vitest";
import { buildSystemPrompt } from "../src/services/learning";
import { chunkText, keywords, rankByOverlap } from "../src/services/knowledge";
import { readSse } from "../src/lib/sse";

describe("knowledge", () => {
  it("chunks long text with overlap and no empty chunks", () => {
    const text = Array.from({ length: 80 }, (_, i) => `Sentence number ${i} about flutter widgets.`).join(" ");
    const chunks = chunkText(text, 400, 50);
    expect(chunks.length).toBeGreaterThan(3);
    expect(chunks.every((c) => c.length > 0 && c.length <= 400)).toBe(true);
  });
  it("drops stop words from keywords", () => {
    expect(keywords("How do I deploy the Flutter app?")).toEqual(["deploy", "flutter", "app"]);
  });
  it("ranks by overlap", () => {
    const r = rankByOverlap(["likes python", "prefers dart and flutter", "lives near sea"], (s) => s, "write flutter code in dart", 2);
    expect(r[0]).toBe("prefers dart and flutter");
  });
  it("builds a prompt that includes learned context", () => {
    const p = buildSystemPrompt({ name: "Coach", systemPrompt: "" }, { memories: ["User prefers short answers"], knowledge: [{ sourceId: "s1", title: "Doc A", content: "Alpha facts", score: 1 }], examples: [{ input: "hi", output: "hello" }] });
    expect(p).toContain("You are Coach");
    expect(p).toContain("User prefers short answers");
    expect(p).toContain(`<source id="1" title="Doc A">`);
    expect(p).toContain("User: hi");
  });
});

describe("readSse", () => {
  it("parses events split across chunks", async () => {
    const enc = new TextEncoder();
    const parts = ["data: {\"a\":", "1}\n\nevent: x\r\ndata: two\n", "\n: ping\n\ndata: [DONE]\n\n"];
    const body = new ReadableStream<Uint8Array>({ start(c) { parts.forEach((p) => c.enqueue(enc.encode(p))); c.close(); } });
    const out = [];
    for await (const e of readSse(body)) out.push(e);
    expect(out).toEqual([{ event: undefined, data: '{"a":1}' }, { event: "x", data: "two" }, { event: undefined, data: "[DONE]" }]);
  });
});
