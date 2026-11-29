import { zValidator } from "@hono/zod-validator";
import { eq, sql } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { profiles, user as userTable } from "../db/schema";
import type { AppEnv } from "../env";

export const profile = new Hono<AppEnv>();

profile.get("/profile", async (c) => {
  const db = c.get("db");
  const id = c.get("user").id;
  const [u] = await db.select().from(userTable).where(eq(userTable.id, id)).limit(1);
  const [p] = await db.select().from(profiles).where(eq(profiles.userId, id)).limit(1);
  const [s] = (await db.execute<{ agents: number; conversations: number; keys: number }>(sql`
    select (select count(*)::int from agents where user_id = ${id}) as agents,
           (select count(*)::int from conversations where user_id = ${id}) as conversations,
           (select count(*)::int from provider_keys where user_id = ${id} and enabled) as keys`)).rows;
  return c.json({
    user: { id: u!.id, name: u!.name, email: u!.email, image: u!.image, createdAt: u!.createdAt },
    profile: {
      website: p?.website ?? null, country: p?.country ?? null, languages: p?.languages ?? [],
      linkedin: p?.linkedin ?? null, avatarData: p?.avatarData ?? null, preferences: p?.preferences ?? {},
    },
    stats: s ?? { agents: 0, conversations: 0, keys: 0 },
  });
});

const patchBody = z.object({
  name: z.string().trim().min(1).max(80).optional(),
  website: z.union([z.url({ protocol: /^https?$/ }).max(300), z.literal("")]).optional(),
  country: z.string().max(80).nullable().optional(),
  languages: z.array(z.string().max(40)).max(10).optional(),
  linkedin: z.string().trim().regex(/^[A-Za-z0-9-_%]{0,100}$/, "Use just your LinkedIn username").optional(),
  // Small avatar stored inline (≤ 200 KB data URI), or a built-in 3D agent avatar as
  // "agent:<style>:<palette>" (rendered by the app). Larger files belong in object storage.
  avatarData: z.string().max(200_000).regex(/^(data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+|agent:[a-z]{2,16}:[a-z]{2,16})$/).nullable().optional(),
  preferences: z.record(z.string(), z.unknown()).optional(),
});

profile.patch("/profile", zValidator("json", patchBody), async (c) => {
  const db = c.get("db");
  const id = c.get("user").id;
  const { name, ...rest } = c.req.valid("json");
  if (name) await db.update(userTable).set({ name, updatedAt: new Date() }).where(eq(userTable.id, id));
  const values = { ...rest, website: rest.website === "" ? null : rest.website, updatedAt: new Date() };
  await db.insert(profiles).values({ userId: id, ...values }).onConflictDoUpdate({ target: profiles.userId, set: values });
  return c.json({ saved: true });
});

/** Deletes the user; every owned row cascades (agents, chats, keys, memories, API keys). */
profile.delete("/account", async (c) => {
  await c.get("db").delete(userTable).where(eq(userTable.id, c.get("user").id));
  return c.json({ deleted: true });
});
