import { zValidator } from "@hono/zod-validator";
import { Hono } from "hono";
import { z } from "zod";
import type { AppEnv } from "../env";
import { deliveryStatus } from "../lib/email-delivery";
import { checkUnsubscribeToken, emailUpdatesEnabled, setEmailUpdates } from "../services/email-prefs";

/** Public one-click unsubscribe (RFC 8058) for product-update emails. */
export const emailPublic = new Hono<AppEnv>();

const page = (title: string, body: string) => `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><title>Rabbit AI · ${title}</title>
<style>body{font-family:system-ui,sans-serif;background:#f4f4f6;color:#0a0a0c;display:grid;place-items:center;min-height:100vh;margin:0}
main{background:#fff;border:1px solid #e7e5e4;border-radius:24px;padding:32px;max-width:380px;width:calc(100% - 48px);text-align:center}
h1{font-size:22px;margin:0 0 10px}p{color:#57534e;line-height:1.5}button{margin-top:8px;padding:13px 24px;border:0;border-radius:999px;color:#fff;font-size:15px;font-weight:700;cursor:pointer;
background:linear-gradient(135deg,#6366F1,#A855F7 55%,#14B8A6)}</style></head><body><main>${body}</main></body></html>`;

const params = z.object({ u: z.string().min(1).max(64), t: z.string().min(10).max(100) });

emailPublic.get("/unsubscribe", zValidator("query", params, (r, c) => (r.success ? undefined : c.html(page("Link problem", "<h1>This link isn’t valid</h1><p>Open the latest email and try again.</p>"), 400))), async (c) => {
  const { u, t } = c.req.valid("query");
  if (!(await checkUnsubscribeToken(c.env.BETTER_AUTH_SECRET, u, t))) return c.html(page("Link problem", "<h1>This link isn’t valid</h1><p>Open the latest email and try again.</p>"), 400);
  // Confirm with a button so link scanners that prefetch URLs can't unsubscribe people.
  return c.html(page("Unsubscribe", `<h1>Stop product updates?</h1><p>You’ll still get account and security emails.</p>
<form method="post"><button>Unsubscribe</button></form>`));
});

emailPublic.post("/unsubscribe", zValidator("query", params), async (c) => {
  const { u, t } = c.req.valid("query");
  if (!(await checkUnsubscribeToken(c.env.BETTER_AUTH_SECRET, u, t))) return c.html(page("Link problem", "<h1>This link isn’t valid</h1>"), 400);
  await setEmailUpdates(c.get("db"), u, false).catch(() => undefined); // unknown user: nothing to do
  return c.html(page("Unsubscribed", "<h1>You’re unsubscribed</h1><p>No more product updates. You can turn them back on in Profile &amp; Settings.</p>"));
});

/**
 * Whether the latest sign-up code email to this address was accepted (recent attempts only), so
 * the verify screen can explain a failed delivery instead of waiting forever.
 */
emailPublic.get("/delivery", zValidator("query", z.object({ email: z.string().trim().toLowerCase().email().max(254) })), (c) => {
  c.header("Cache-Control", "no-store");
  return c.json(deliveryStatus(c.req.valid("query").email));
});

/** Signed-in preference (mounted under /v1). */
export const emailPrefs = new Hono<AppEnv>();

emailPrefs.get("/email-preferences", async (c) => c.json({ updates: await emailUpdatesEnabled(c.get("db"), c.get("user").id) }));

emailPrefs.put("/email-preferences", zValidator("json", z.object({ updates: z.boolean() })), async (c) => {
  await setEmailUpdates(c.get("db"), c.get("user").id, c.req.valid("json").updates);
  return c.json({ updates: c.req.valid("json").updates });
});
