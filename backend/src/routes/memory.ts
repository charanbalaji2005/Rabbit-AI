import { zValidator } from "@hono/zod-validator";
import { and, desc, eq } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { profiles, userMemories } from "../db/schema";
import type { AppEnv } from "../env";
import { HttpError } from "../lib/errors";
import { embed } from "../services/rag";
import { memorySettings, rememberForUser } from "../services/user-memory";

/** Personal memory stored in Neon: list, add, edit, pin, toggle, delete, clear, settings. */
export const memory = new Hono<AppEnv>();

memory.get("/memory", async (c) => {
  const db = c.get("db");
  const userId = c.get("user").id;
  const rows = await db.select({
    id: userMemories.id, content: userMemories.content, category: userMemories.category, source: userMemories.source, reason: userMemories.reason,
    enabled: userMemories.enabled, pinned: userMemories.pinned, createdAt: userMemories.createdAt, updatedAt: userMemories.updatedAt,
  }).from(userMemories).where(eq(userMemories.userId, userId)).orderBy(desc(userMemories.pinned), desc(userMemories.updatedAt)).limit(500);
  return c.json({ memories: rows, settings: await memorySettings(db, userId) });
});

memory.post("/memory", zValidator("json", z.object({ content: z.string().trim().min(3).max(400), category: z.enum(["fact", "preference", "instruction"]).default("fact") })), async (c) => {
  const body = c.req.valid("json");
  const r = await rememberForUser(c.get("db"), c.env, c.get("user").id, { ...body, source: "manual", reason: "You added this." });
  return c.json({ result: r }, r === "stored" ? 201 : 200);
});

memory.patch("/memory/:id", zValidator("json", z.object({
  content: z.string().trim().min(3).max(400).optional(), enabled: z.boolean().optional(), pinned: z.boolean().optional(),
  category: z.enum(["fact", "preference", "instruction"]).optional(),
})), async (c) => {
  const body = c.req.valid("json");
  const embedding = body.content ? ((await embed(c.env, [body.content])) ?? [])[0] ?? null : undefined;
  const [row] = await c.get("db").update(userMemories).set({ ...body, ...(embedding !== undefined ? { embedding } : {}), updatedAt: new Date() })
    .where(and(eq(userMemories.id, c.req.param("id")), eq(userMemories.userId, c.get("user").id))).returning({ id: userMemories.id });
  if (!row) throw new HttpError(404, "Memory not found");
  return c.json({ saved: true });
});

memory.delete("/memory/:id", async (c) => {
  await c.get("db").delete(userMemories).where(and(eq(userMemories.id, c.req.param("id")), eq(userMemories.userId, c.get("user").id)));
  return c.json({ deleted: true });
});

memory.delete("/memory", async (c) => {
  await c.get("db").delete(userMemories).where(eq(userMemories.userId, c.get("user").id));
  return c.json({ cleared: true });
});

memory.patch("/memory-settings", zValidator("json", z.object({ enabled: z.boolean().optional(), auto: z.boolean().optional() })), async (c) => {
  const db = c.get("db");
  const userId = c.get("user").id;
  const b = c.req.valid("json");
  const values = { ...(b.enabled !== undefined ? { memoryEnabled: b.enabled } : {}), ...(b.auto !== undefined ? { memoryAuto: b.auto } : {}), updatedAt: new Date() };
  await db.insert(profiles).values({ userId, ...values }).onConflictDoUpdate({ target: profiles.userId, set: values });
  return c.json({ settings: await memorySettings(db, userId) });
});
