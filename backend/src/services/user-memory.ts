import { and, desc, eq, sql } from "drizzle-orm";
import type { DB } from "../db/client";
import { profiles, userMemories } from "../db/schema";
import type { Env } from "../env";
import { rankByOverlap } from "./knowledge";
import { embed, vecLiteral } from "./rag";
import { smallModel } from "./tools";

export async function memorySettings(db: DB, userId: string) {
  const [p] = await db.select({ enabled: profiles.memoryEnabled, auto: profiles.memoryAuto }).from(profiles).where(eq(profiles.userId, userId)).limit(1);
  return { enabled: p?.enabled ?? true, auto: p?.auto ?? true };
}

/** Pinned + semantically relevant personal memories (pgvector), keyword fallback. Max 8. */
export async function recallUserMemories(db: DB, env: Env, userId: string, query: string, limit = 8): Promise<string[]> {
  const rows = await db.select().from(userMemories)
    .where(and(eq(userMemories.userId, userId), eq(userMemories.enabled, true))).orderBy(desc(userMemories.pinned), desc(userMemories.updatedAt)).limit(300);
  if (!rows.length) return [];
  const pinned = rows.filter((r) => r.pinned || r.category === "instruction").slice(0, 4);
  let relevant: typeof rows = [];
  const [qv] = rows.some((r) => r.embedding) ? (await embed(env, [query])) ?? [] : [];
  if (qv) {
    const ids = (await db.execute<{ id: string }>(sql`
      select id from user_memories where user_id = ${userId} and enabled and embedding is not null
        and embedding <=> ${vecLiteral(qv)}::vector < 0.6
      order by embedding <=> ${vecLiteral(qv)}::vector limit ${limit}`)).rows.map((r) => r.id);
    relevant = rows.filter((r) => ids.includes(r.id));
  }
  if (!relevant.length) relevant = rankByOverlap(rows, (r) => r.content, query, limit);
  return [...new Map([...pinned, ...relevant].map((r) => [r.id, r.content])).values()].slice(0, limit);
}

/** Saves one memory with deduplication (exact text or near-identical embedding). */
export async function rememberForUser(db: DB, env: Env, userId: string, item: { content: string; category: string; source: string; reason: string }) {
  const content = item.content.trim().replace(/\s+/g, " ");
  if (content.length < 4 || content.length > 400) return "skipped" as const;
  const [vec] = (await embed(env, [content])) ?? [];
  const dup = (await db.execute<{ id: string }>(vec
    ? sql`select id from user_memories where user_id = ${userId} and (lower(content) = lower(${content}) or (embedding is not null and embedding <=> ${vecLiteral(vec)}::vector < 0.08)) limit 1`
    : sql`select id from user_memories where user_id = ${userId} and lower(content) = lower(${content}) limit 1`)).rows[0];
  if (dup) {
    await db.update(userMemories).set({ updatedAt: new Date() }).where(eq(userMemories.id, dup.id));
    return "duplicate" as const;
  }
  await db.insert(userMemories).values({ userId, content, category: item.category, source: item.source, reason: item.reason.slice(0, 300), embedding: vec ?? null });
  return "stored" as const;
}

/**
 * Learns durable, non-sensitive facts from a conversation using a free small model
 * (Workers AI / Groq 8B), so it never spends the user's keys or free messages.
 */
export async function learnFromChat(db: DB, env: Env, userId: string, transcript: { role: string; content: string }[]) {
  const known = await db.select({ content: userMemories.content }).from(userMemories).where(eq(userMemories.userId, userId)).orderBy(desc(userMemories.updatedAt)).limit(30);
  const raw = await smallModel(env,
    'Extract at most 2 NEW lasting facts or preferences the USER stated about themselves or how they like answers (role, stack, tone, goals). Skip temporary, already-known or sensitive things (health, money, passwords, IDs, exact location, other people). JSON only: {"items":[{"content":"…","category":"fact|preference","reason":"short quote"}]}',
    `Known:\n${known.map((k) => `- ${k.content}`).join("\n") || "(none)"}\n\n${transcript.map((m) => `${m.role}: ${m.content.slice(0, 600)}`).join("\n")}`, 220);
  if (!raw) return 0;
  let items: { content?: string; category?: string; reason?: string }[] = [];
  try {
    items = (JSON.parse(raw.slice(raw.indexOf("{"), raw.lastIndexOf("}") + 1)) as { items?: typeof items }).items ?? [];
  } catch {
    return 0;
  }
  let n = 0;
  for (const it of items.slice(0, 2)) {
    if (typeof it.content !== "string") continue;
    const r = await rememberForUser(db, env, userId, { content: it.content, category: it.category === "preference" ? "preference" : "fact", source: "conversation", reason: typeof it.reason === "string" ? it.reason : "Mentioned in chat" });
    if (r === "stored") n++;
  }
  return n;
}
