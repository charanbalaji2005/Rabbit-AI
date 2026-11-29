import { zValidator } from "@hono/zod-validator";
import { sql } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { type EmailMessage, EmailError, sendMail, sendMailBatch } from "../../lib/email";
import { updateEmail } from "../../lib/email-templates";
import { unsubscribeUrl } from "../../services/email-prefs";
import { type AdminEnv, auditAs, requireElevated, requireOwner } from "./guard";
import { num } from "./util";

/** Product-update emails. Only verified, non-banned users who haven't unsubscribed receive them. */
export const adminEmails = new Hono<AdminEnv>();

const MAX_RECIPIENTS = 5000;

const recipients = sql`
  from "user" u left join profiles p on p.user_id = u.id
  where u.email_verified and not u.banned and coalesce((p.preferences ->> 'emailUpdates')::boolean, true)`;

adminEmails.get("/audience", async (c) => {
  const r = await c.get("db").execute(sql`select count(*)::int as n ${recipients}`);
  return c.json({ recipients: num(r.rows[0]?.n), configured: Boolean(c.env.RESEND_API_KEY), from: c.env.EMAIL_FROM ?? null });
});

const body = z.object({
  subject: z.string().trim().min(3).max(150),
  body: z.string().trim().min(10).max(10_000),
  ctaLabel: z.string().trim().max(40).optional(),
  ctaUrl: z.string().trim().url().startsWith("https://").max(500).optional(),
  audience: z.enum(["test", "all"]),
});

adminEmails.post("/broadcast", requireOwner, requireElevated, zValidator("json", body), async (c) => {
  const db = c.get("db");
  const admin = c.get("admin");
  const b = c.req.valid("json");
  const base = c.env.BETTER_AUTH_URL;
  const build = async (u: { id: string; name: string; email: string }): Promise<EmailMessage> => {
    const unsub = await unsubscribeUrl(base, c.env.BETTER_AUTH_SECRET, u.id);
    const m = updateEmail(b.subject, b.body, { name: u.name, ctaLabel: b.ctaLabel, ctaUrl: b.ctaUrl, unsubscribeUrl: unsub });
    return {
      to: u.email, ...m,
      headers: { "List-Unsubscribe": `<${unsub}>`, "List-Unsubscribe-Post": "List-Unsubscribe=One-Click" },
      tags: [{ name: "type", value: "product_update" }],
    };
  };
  try {
    if (b.audience === "test") {
      await sendMail(c.env, await build({ id: admin.id, name: admin.name, email: admin.email }));
      await auditAs(c, "email.update.test", "email", undefined, { subject: b.subject, to: admin.email });
      return c.json({ sent: 1, audience: "test", message: `Test sent to ${admin.email}.` });
    }
    const rows = await db.execute(sql`select u.id, u.name, u.email ${recipients} order by u.created_at limit ${MAX_RECIPIENTS + 1}`);
    if (rows.rows.length > MAX_RECIPIENTS) return c.json({ error: `More than ${MAX_RECIPIENTS} recipients; use a dedicated newsletter tool for lists this large.` }, 422);
    const messages = await Promise.all(rows.rows.map((r) => build({ id: String(r.id), name: String(r.name ?? ""), email: String(r.email) })));
    const sent = await sendMailBatch(c.env, messages);
    await auditAs(c, "email.update.broadcast", "email", undefined, { subject: b.subject, recipients: sent });
    return c.json({ sent, audience: "all", message: `Sent to ${sent} people.` });
  } catch (e) {
    const msg = e instanceof EmailError ? e.message : "Sending failed.";
    await auditAs(c, "email.update.failed", "email", undefined, { subject: b.subject, audience: b.audience, error: msg.slice(0, 300) });
    return c.json({ error: msg }, 502);
  }
});
