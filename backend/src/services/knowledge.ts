import { sql } from "drizzle-orm";
import type { DB } from "../db/client";

const STOP = new Set(["the", "and", "for", "are", "but", "not", "you", "your", "with", "this", "that", "from", "have", "what", "when", "how", "why", "can", "will", "about", "into", "they", "them", "was", "were", "has", "had", "its", "our", "out", "who", "which", "would", "could", "should", "there", "their", "please", "tell", "give", "make"]);

export function keywords(text: string, max = 12): string[] {
  const words = text.toLowerCase().match(/[a-z0-9]{3,}/g) ?? [];
  return [...new Set(words.filter((w) => !STOP.has(w)))].slice(0, max);
}

/** Splits text into ~1,200 character chunks on paragraph/sentence boundaries with overlap. */
export function chunkText(text: string, size = 1200, overlap = 150): string[] {
  const clean = text.replace(/\r\n/g, "\n").replace(/\n{3,}/g, "\n\n").trim();
  if (!clean) return [];
  if (clean.length <= size) return [clean];
  const chunks: string[] = [];
  let start = 0;
  while (start < clean.length) {
    let end = Math.min(start + size, clean.length);
    if (end < clean.length) {
      const window = clean.slice(start, end);
      const cut = Math.max(window.lastIndexOf("\n\n"), window.lastIndexOf(". "));
      if (cut > size * 0.5) end = start + cut + 1;
    }
    chunks.push(clean.slice(start, end).trim());
    if (end >= clean.length) break;
    start = Math.max(end - overlap, start + 1);
  }
  return chunks.filter(Boolean);
}

/** Full-text retrieval over an agent's knowledge (Postgres tsvector, no embedding cost). */
export async function searchKnowledge(db: DB, agentId: string, query: string, limit = 4): Promise<string[]> {
  const terms = keywords(query);
  if (!terms.length) return [];
  const tsq = terms.join(" | ");
  const rows = await db.execute<{ content: string }>(sql`
    select content from knowledge_chunks
    where agent_id = ${agentId} and tsv @@ to_tsquery('english', ${tsq})
    order by ts_rank(tsv, to_tsquery('english', ${tsq})) desc
    limit ${limit}`);
  return rows.rows.map((r) => r.content);
}

/** Ranks short texts by keyword overlap with the query. */
export function rankByOverlap<T>(items: T[], text: (t: T) => string, query: string, limit: number): T[] {
  const q = new Set(keywords(query, 30));
  return items
    .map((item) => ({ item, score: keywords(text(item), 60).filter((w) => q.has(w)).length }))
    .filter((x) => x.score > 0)
    .sort((a, b) => b.score - a.score)
    .slice(0, limit)
    .map((x) => x.item);
}
