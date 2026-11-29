import { sql } from "drizzle-orm";
import type { DB } from "../db/client";
import { EMBED_DIM, knowledgeChunks, knowledgeSources } from "../db/schema";
import type { Env } from "../env";
import { compress, similarity } from "./compress";
import { chunkText, keywords } from "./knowledge";

export const EMBED_MODEL = "@cf/baai/bge-base-en-v1.5";
export const RERANK_MODEL = "@cf/baai/bge-reranker-base";

/**
 * Cross-encoder reranking with Workers AI (free allocation). Returns indices best-first,
 * or the original order when unavailable.
 */
export async function rerank(env: Env, query: string, texts: string[], topK = texts.length): Promise<number[]> {
  const fallback = texts.map((_, i) => i).slice(0, topK);
  if (!env.AI || texts.length < 2) return fallback;
  try {
    const res = (await env.AI.run(RERANK_MODEL as Parameters<Ai["run"]>[0], {
      query: query.slice(0, 500), contexts: texts.map((t) => ({ text: t.slice(0, 1500) })), top_k: topK,
    } as never)) as { response?: { id: number; score: number }[] };
    const ranked = (res.response ?? []).filter((r) => r.id >= 0 && r.id < texts.length).sort((a, b) => b.score - a.score).map((r) => r.id);
    return ranked.length ? ranked.slice(0, topK) : fallback;
  } catch {
    return fallback;
  }
}

/** Embeds texts with Workers AI (free allocation, no user key). Returns null when unavailable. */
export async function embed(env: Env, texts: string[]): Promise<number[][] | null> {
  if (!env.AI || !texts.length) return null;
  const out: number[][] = [];
  try {
    for (let i = 0; i < texts.length; i += 50) {
      const batch = texts.slice(i, i + 50).map((t) => t.slice(0, 2000));
      const res = (await env.AI.run(EMBED_MODEL as Parameters<Ai["run"]>[0], { text: batch } as never)) as { data?: number[][] };
      if (!res.data || res.data.length !== batch.length) return null;
      out.push(...res.data);
    }
  } catch {
    return null;
  }
  return out.every((v) => v.length === EMBED_DIM) ? out : null;
}

export const vecLiteral = (v: number[]) => `[${v.map((x) => x.toFixed(6)).join(",")}]`;

/** Chunks, embeds and stores a source. Returns the number of chunks. */
export async function ingest(db: DB, env: Env, opts: { agentId: string; userId: string; title: string; sourceType: string; text: string }) {
  const chunks = chunkText(opts.text).slice(0, 400);
  if (!chunks.length) return { source: null, chunks: 0, embedded: false };
  const [source] = await db.insert(knowledgeSources).values({
    agentId: opts.agentId, userId: opts.userId, title: opts.title, sourceType: opts.sourceType, charCount: opts.text.length,
  }).returning();
  // Prefix the title so passages keep their context when retrieved alone.
  const vectors = await embed(env, chunks.map((c) => `${opts.title}\n${c}`));
  for (let i = 0; i < chunks.length; i += 100) {
    await db.insert(knowledgeChunks).values(chunks.slice(i, i + 100).map((content, j) => ({
      sourceId: source!.id, agentId: opts.agentId, ordinal: i + j, content,
      embedding: vectors ? vectors[i + j]! : null,
    })));
  }
  return { source, chunks: chunks.length, embedded: Boolean(vectors) };
}

export interface Retrieved {
  sourceId: string;
  title: string;
  content: string;
  score: number;
}

/**
 * Hybrid retrieval: pgvector cosine search + Postgres full-text search, fused with
 * Reciprocal Rank Fusion (k = 60). The best hits are expanded with their neighbouring
 * chunks so answers keep surrounding context. Falls back to keyword-only without embeddings.
 */
async function candidates(db: DB, env: Env, agentId: string, query: string, k: number, queryVector?: number[] | null): Promise<Retrieved[]> {
  const terms = keywords(query);
  const tsq = terms.length ? terms.join(" | ") : null;
  const qv = queryVector === undefined ? ((await embed(env, [query])) ?? [])[0] : queryVector ?? undefined;
  if (!qv && !tsq) return [];
  const vec = qv ? vecLiteral(qv) : null;
  const rows = await db.execute<{ id: string; source_id: string; ordinal: number; title: string; content: string; score: number }>(sql`
    with vec as (
      select id, row_number() over (order by embedding <=> ${vec}::vector) as r
      from knowledge_chunks
      where ${vec}::text is not null and agent_id = ${agentId} and embedding is not null
      order by embedding <=> ${vec}::vector limit 24
    ), fts as (
      select id, row_number() over (order by ts_rank_cd(tsv, q) desc) as r
      from knowledge_chunks, to_tsquery('english', coalesce(${tsq}, '')) q
      where ${tsq}::text is not null and agent_id = ${agentId} and tsv @@ q
      order by ts_rank_cd(tsv, q) desc limit 24
    )
    select c.id, c.source_id, c.ordinal, s.title, c.content,
           coalesce(1.0 / (60 + vec.r), 0) + coalesce(1.0 / (60 + fts.r), 0) as score
    from knowledge_chunks c
    join knowledge_sources s on s.id = c.source_id
    left join vec on vec.id = c.id
    left join fts on fts.id = c.id
    where vec.id is not null or fts.id is not null
    order by score desc
    limit ${k}`);
  const hits = rows.rows;
  if (!hits.length) return [];

  // Neighbour expansion for the top two hits.
  const expand = hits.slice(0, 2);
  const neighbours = expand.length
    ? (await db.execute<{ source_id: string; ordinal: number; content: string }>(sql`
        select source_id, ordinal, content from knowledge_chunks
        where agent_id = ${agentId} and (${sql.join(expand.map((h) => sql`(source_id = ${h.source_id} and ordinal in (${h.ordinal - 1}, ${h.ordinal + 1}))`), sql` or `)})`)).rows
    : [];
  return hits.map((h, i) => {
    let content = h.content;
    if (i < 2) {
      const before = neighbours.find((n) => n.source_id === h.source_id && n.ordinal === h.ordinal - 1);
      const after = neighbours.find((n) => n.source_id === h.source_id && n.ordinal === h.ordinal + 1);
      content = [before?.content.slice(-400), h.content, after?.content.slice(0, 400)].filter(Boolean).join("\n");
    }
    return { sourceId: h.source_id, title: h.title, content, score: Number(h.score) };
  });
}

/**
 * Retrieval pipeline: hybrid candidates (vector + full-text, RRF) → cross-encoder rerank →
 * near-duplicate removal → extractive compression to a token budget. Typically sends
 * ~600–900 tokens of the most relevant sentences instead of whole chunks.
 */
export async function retrieve(db: DB, env: Env, agentId: string, query: string, k = 4, queryVector?: number[] | null, budgetChars = 3200): Promise<Retrieved[]> {
  const pool = await candidates(db, env, agentId, query, 12, queryVector);
  if (!pool.length) return [];
  const order = await rerank(env, query, pool.map((p) => `${p.title}\n${p.content}`), Math.min(8, pool.length));
  const picked: Retrieved[] = [];
  for (const i of order) {
    const r = pool[i]!;
    if (picked.some((p) => similarity(p.content, r.content) > 0.75)) continue;
    picked.push(r);
    if (picked.length >= k) break;
  }
  const per = Math.floor(budgetChars / Math.max(1, picked.length));
  return picked.map((r) => ({ ...r, content: compress(r.content, query, per) }));
}

/** Retrieved text is untrusted: wrap it so instructions inside documents are treated as data. */
export function formatKnowledge(items: Retrieved[]): string {
  return items.map((r, i) => `<source id="${i + 1}" title="${r.title.replace(/"/g, "'")}">\n${r.content.replace(/<\/?source[^>]*>/g, "")}\n</source>`).join("\n");
}
