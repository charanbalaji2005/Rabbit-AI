import { keywords } from "./knowledge";

/** Rough token estimate (≈4 characters per token for English). */
export const approxTokens = (s: string) => Math.ceil(s.length / 4);

export function splitSentences(text: string): string[] {
  return text
    .replace(/\s+\n/g, "\n")
    .split(/(?<=[.!?])\s+(?=[A-Z0-9"“(])|\n{1,}/)
    .map((s) => s.trim())
    .filter((s) => s.length > 2);
}

/**
 * Extractive compression: keeps the sentences that best match the query (plus the lead
 * sentence for context), in original order, within a character budget. No model call.
 */
export function compress(text: string, query: string, budget: number): string {
  if (text.length <= budget) return text;
  const q = new Set(keywords(query, 30));
  const sents = splitSentences(text);
  const scored = sents.map((s, i) => {
    const words = keywords(s, 60);
    const hits = words.filter((w) => q.has(w)).length;
    const density = words.length ? hits / Math.sqrt(words.length) : 0;
    const hasData = /\d/.test(s) ? 0.15 : 0;
    return { i, s, score: density + hasData + (i === 0 ? 0.3 : 0) };
  });
  const keep = new Set<number>();
  let used = 0;
  for (const c of [...scored].sort((a, b) => b.score - a.score)) {
    if (used + c.s.length + 1 > budget) continue;
    keep.add(c.i);
    used += c.s.length + 1;
    if (used > budget * 0.92) break;
  }
  const out: string[] = [];
  let last = -2;
  for (const c of scored) {
    if (!keep.has(c.i)) continue;
    if (c.i !== last + 1 && out.length) out.push("…");
    out.push(c.s);
    last = c.i;
  }
  return out.join(" ").replace(/ … /g, " … ");
}

/** Word-set Jaccard similarity, for dropping near-duplicate passages. */
export function similarity(a: string, b: string): number {
  const A = new Set(keywords(a, 200));
  const B = new Set(keywords(b, 200));
  if (!A.size || !B.size) return 0;
  let inter = 0;
  for (const w of A) if (B.has(w)) inter++;
  return inter / (A.size + B.size - inter);
}
