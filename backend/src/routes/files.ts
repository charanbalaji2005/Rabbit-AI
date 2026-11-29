import { zValidator } from "@hono/zod-validator";
import { and, eq } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { attachments, conversations, profiles } from "../db/schema";
import type { AppEnv } from "../env";
import { HttpError } from "../lib/errors";
import { processUpload } from "../services/attachments";
import { hashPin, issueUnlockToken, safeEqual, verifyUnlockToken } from "../services/chat-lock";

export const files = new Hono<AppEnv>();

/* ---------- Chat attachments ---------- */

const publicView = (r: typeof attachments.$inferSelect) => ({
  id: r.id, name: r.name, mime: r.mime, size: r.size, kind: r.kind, status: r.status, error: r.error, meta: { ...r.meta, table: undefined }, createdAt: r.createdAt,
});

/** One file per request (multipart "file"). Processing happens before the response, so status is final. */
files.post("/attachments", async (c) => {
  const db = c.get("db");
  const user = c.get("user");
  const form = await c.req.parseBody();
  const file = form["file"];
  if (!(file instanceof File)) throw new HttpError(400, "Attach a file in the “file” field.");
  const name = file.name.replace(/[\\/\u0000-\u001f]/g, "_").slice(0, 200) || "file";
  const bytes = new Uint8Array(await file.arrayBuffer());
  try {
    const p = await processUpload(name, bytes);
    const [row] = await db.insert(attachments).values({
      userId: user.id, name, mime: p.mime, size: bytes.byteLength, kind: p.kind, status: "ready", text: p.text ?? null, imageData: p.imageData ?? null, meta: p.meta,
    }).returning();
    return c.json({ attachment: publicView(row!) }, 201);
  } catch (e) {
    if (e instanceof HttpError) {
      const [row] = await db.insert(attachments).values({ userId: user.id, name, mime: file.type || "application/octet-stream", size: bytes.byteLength, kind: "document", status: "failed", error: e.message }).returning();
      return c.json({ error: e.message, attachment: publicView(row!) }, e.status);
    }
    throw e;
  }
});

/** Preview: text excerpt, table rows (CSV/XLSX) or the image. Owner only; locked chats need an unlock token. */
files.get("/attachments/:id", async (c) => {
  const db = c.get("db");
  const user = c.get("user");
  const [row] = await db.select().from(attachments).where(and(eq(attachments.id, c.req.param("id")), eq(attachments.userId, user.id))).limit(1);
  if (!row) throw new HttpError(404, "File not found");
  if (row.conversationId) {
    const [conv] = await db.select({ locked: conversations.locked }).from(conversations).where(eq(conversations.id, row.conversationId)).limit(1);
    if (conv?.locked && !(await verifyUnlockToken(c.env.BETTER_AUTH_SECRET, user.id, c.req.header("x-chat-unlock")))) throw new HttpError(403, "This file belongs to a locked chat.");
  }
  return c.json({
    attachment: publicView(row),
    preview: { text: row.text?.slice(0, 20_000) ?? null, table: (row.meta.table as string[][] | undefined) ?? null, image: row.imageData ? `data:${row.mime};base64,${row.imageData}` : null },
  });
});

files.delete("/attachments/:id", async (c) => {
  await c.get("db").delete(attachments).where(and(eq(attachments.id, c.req.param("id")), eq(attachments.userId, c.get("user").id)));
  return c.json({ deleted: true });
});

/* ---------- Chat lock ---------- */

const pin = z.string().regex(/^\d{4,8}$/, "Use 4 to 8 digits");

async function profileOf(c: { get: AppEnv["Variables"] extends infer V ? <K extends keyof V>(k: K) => V[K] : never }) {
  const db = c.get("db");
  const id = c.get("user").id;
  const [p] = await db.select().from(profiles).where(eq(profiles.userId, id)).limit(1);
  if (p) return p;
  const [created] = await db.insert(profiles).values({ userId: id }).returning();
  return created!;
}

async function checkPin(c: Parameters<typeof profileOf>[0], given: string) {
  const p = await profileOf(c);
  if (!p.chatLockHash || !p.chatLockSalt) throw new HttpError(409, "Set a chat lock PIN first.");
  if (p.lockedUntil && p.lockedUntil > new Date()) {
    throw new HttpError(429, `Too many wrong PINs. Try again in ${Math.ceil((p.lockedUntil.getTime() - Date.now()) / 60_000)} min.`);
  }
  const { hash } = await hashPin(given, p.chatLockSalt);
  const db = c.get("db");
  if (!safeEqual(hash, p.chatLockHash)) {
    const failures = p.lockFailures + 1;
    await db.update(profiles).set({ lockFailures: failures >= 5 ? 0 : failures, lockedUntil: failures >= 5 ? new Date(Date.now() + 15 * 60_000) : null }).where(eq(profiles.userId, p.userId));
    throw new HttpError(403, failures >= 5 ? "Too many wrong PINs. Locked for 15 minutes." : `Wrong PIN. ${5 - failures} tries left.`);
  }
  if (p.lockFailures) await db.update(profiles).set({ lockFailures: 0, lockedUntil: null }).where(eq(profiles.userId, p.userId));
}

files.get("/chat-lock", async (c) => c.json({ hasPin: Boolean((await profileOf(c)).chatLockHash) }));

files.put("/chat-lock", zValidator("json", z.object({ pin, currentPin: z.string().optional() })), async (c) => {
  const p = await profileOf(c);
  const body = c.req.valid("json");
  if (p.chatLockHash) await checkPin(c, body.currentPin ?? "");
  const { hash, salt } = await hashPin(body.pin);
  await c.get("db").update(profiles).set({ chatLockHash: hash, chatLockSalt: salt, lockFailures: 0, lockedUntil: null }).where(eq(profiles.userId, p.userId));
  return c.json({ saved: true, ...(await issueUnlockToken(c.env.BETTER_AUTH_SECRET, c.get("user").id)) });
});

files.post("/chat-lock/unlock", zValidator("json", z.object({ pin })), async (c) => {
  await checkPin(c, c.req.valid("json").pin);
  return c.json(await issueUnlockToken(c.env.BETTER_AUTH_SECRET, c.get("user").id));
});

/** Removing the PIN unlocks every locked chat. */
files.delete("/chat-lock", zValidator("json", z.object({ pin })), async (c) => {
  await checkPin(c, c.req.valid("json").pin);
  const db = c.get("db");
  const id = c.get("user").id;
  await db.update(profiles).set({ chatLockHash: null, chatLockSalt: null }).where(eq(profiles.userId, id));
  await db.update(conversations).set({ locked: false }).where(eq(conversations.userId, id));
  return c.json({ removed: true });
});
