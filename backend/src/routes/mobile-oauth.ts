import { and, eq, gt } from "drizzle-orm";
import { Hono, type Context } from "hono";
import { deleteCookie, getCookie, setCookie } from "hono/cookie";
import { createAuth } from "../auth";
import { verification } from "../db/schema";
import type { AppEnv } from "../env";

/**
 * Browser-based social sign-in for native clients: the mobile app (GitHub has no native
 * ID-token flow) and the `rabbit` CLI (Google or GitHub through the website's OAuth client).
 *
 *   1. Client opens  GET /auth/mobile/:provider?challenge=<b64url sha256(verifier)>[&redirect=<loopback>]
 *      in a browser. The mobile app omits redirect (→ rabbitai://auth); the CLI passes
 *      http://127.0.0.1:<port>/callback where it listens for the result.
 *   2. We start Better Auth's OAuth flow in that same browser (state cookie lives there) and
 *      remember the challenge in a short-lived cookie.
 *   3. Provider → /api/auth/callback/:provider → /auth/mobile/done, where the browser now has a
 *      session cookie. We swap it for a one-time code and bounce to  <redirect>?code=…
 *   4. Client POSTs {code, verifier} to /auth/mobile/exchange and gets the bearer token.
 *
 * The session token never appears in a URL, and anything that intercepts the redirect
 * can't redeem the code without the verifier.
 */
export const mobileOAuth = new Hono<AppEnv>();

const APP_SCHEME = "rabbitai://auth";
const PROVIDERS = new Set(["google", "github"]);
/** Only loopback callbacks are accepted besides the app scheme, so codes can't be sent to other sites. */
const LOOPBACK = /^http:\/\/(127\.0\.0\.1|localhost):\d{2,5}\/callback$/;
const CHALLENGE_COOKIE = "rabbit_mobile_challenge";
const CODE_TTL_MS = 2 * 60 * 1000;
const B64URL = /^[A-Za-z0-9_-]{43}$/; // base64url(sha256) without padding

const back = (params: Record<string, string>, target = APP_SCHEME) => `${target}?${new URLSearchParams(params)}`;

/** The app scheme needs an HTML hop (browsers may block scheme redirects); loopback is a plain 302. */
function finish(c: Context<AppEnv>, target: string, params: Record<string, string>) {
  const url = back(params, target);
  return target === APP_SCHEME ? c.html(returnPage(url)) : c.redirect(url, 302);
}

/** Validates a native client's challenge + loopback redirect (undefined redirect = the app). */
export function validFlow(challenge: string | undefined, redirect: string | undefined): { challenge: string; target: string } | null {
  if (!challenge || !B64URL.test(challenge)) return null;
  if (redirect !== undefined && !LOOPBACK.test(redirect)) return null;
  return { challenge, target: redirect ?? APP_SCHEME };
}

/** Remembers the flow in this browser so /auth/mobile/done can mint a code once a session exists. */
export function rememberFlow(c: Context<AppEnv>, challenge: string, target: string) {
  setCookie(c, CHALLENGE_COOKIE, JSON.stringify({ challenge, target }), {
    path: "/auth/mobile",
    httpOnly: true,
    secure: c.env.BETTER_AUTH_URL.startsWith("https://"),
    sameSite: "Lax",
    maxAge: 900,
  });
}

function readFlow(raw: string | undefined): { challenge: string; target: string } | null {
  if (!raw) return null;
  try {
    const v = JSON.parse(raw) as { challenge?: unknown; target?: unknown };
    if (typeof v.challenge !== "string" || !B64URL.test(v.challenge)) return null;
    const target = typeof v.target === "string" && LOOPBACK.test(v.target) ? v.target : APP_SCHEME;
    return { challenge: v.challenge, target };
  } catch {
    // Cookie from before the redirect parameter existed: a bare challenge for the app.
    return B64URL.test(raw) ? { challenge: raw, target: APP_SCHEME } : null;
  }
}

/** Custom-scheme redirects can be swallowed by some browsers, so the page also offers a button. */
function returnPage(target: string): string {
  const href = target.replace(/&/g, "&amp;").replace(/"/g, "&quot;");
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="refresh" content="0;url=${href}"><title>Rabbit AI</title>
<style>body{font-family:system-ui,sans-serif;background:#f5f5f4;color:#0a0a0a;display:grid;place-items:center;min-height:100vh;margin:0;text-align:center}
a{display:inline-block;margin-top:16px;padding:14px 28px;border-radius:999px;background:#000;color:#fff;text-decoration:none}</style></head>
<body><main><p>Returning to Rabbit AI…</p><a href="${href}">Open the app</a></main>
<script>location.replace(${JSON.stringify(target)})</script></body></html>`;
}

function randomCode(): string {
  const b = crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function sha256b64url(s: string): Promise<string> {
  const d = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)));
  return btoa(String.fromCharCode(...d)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

mobileOAuth.get("/done", async (c) => {
  const flow = readFlow(getCookie(c, CHALLENGE_COOKIE));
  deleteCookie(c, CHALLENGE_COOKIE, { path: "/auth/mobile" });
  const target = flow?.target ?? APP_SCHEME;
  const error = c.req.query("error");
  if (error) return finish(c, target, { error });
  if (!flow) return finish(c, target, { error: "expired" });
  const { challenge } = flow;

  const auth = createAuth(c.env, c.get("db"));
  const s = await auth.api.getSession({ headers: c.req.raw.headers });
  if (!s) return finish(c, target, { error: "no_session" });

  const code = randomCode();
  await c.get("db").insert(verification).values({
    id: crypto.randomUUID(),
    identifier: `mobile-oauth:${code}`,
    value: JSON.stringify({ token: s.session.token, challenge }),
    expiresAt: new Date(Date.now() + CODE_TTL_MS),
  });
  return finish(c, target, { code });
});

mobileOAuth.post("/exchange", async (c) => {
  const body = await c.req.json<{ code?: unknown; verifier?: unknown }>().catch(() => ({}) as { code?: unknown; verifier?: unknown });
  const code = typeof body.code === "string" ? body.code : "";
  const verifier = typeof body.verifier === "string" ? body.verifier : "";
  if (!code || verifier.length < 43 || verifier.length > 128) return c.json({ error: "Invalid sign-in code." }, 400);

  const db = c.get("db");
  const [row] = await db
    .delete(verification)
    .where(and(eq(verification.identifier, `mobile-oauth:${code}`), gt(verification.expiresAt, new Date())))
    .returning();
  if (!row) return c.json({ error: "This sign-in link has expired. Try again." }, 400);

  const { token, challenge } = JSON.parse(row.value) as { token: string; challenge: string };
  if ((await sha256b64url(verifier)) !== challenge) return c.json({ error: "Invalid sign-in code." }, 400);
  return c.json({ token });
});

mobileOAuth.get("/:provider", async (c) => {
  const provider = c.req.param("provider");
  const challenge = c.req.query("challenge") ?? "";
  const redirect = c.req.query("redirect");
  if (!PROVIDERS.has(provider)) return c.text("Unknown sign-in provider.", 404);
  if (!B64URL.test(challenge)) return c.text("Missing or invalid challenge.", 400);
  if (redirect !== undefined && !LOOPBACK.test(redirect)) return c.text("Invalid redirect.", 400);
  const target = redirect ?? APP_SCHEME;

  const base = c.env.BETTER_AUTH_URL;
  const done = `${base}/auth/mobile/done`;
  const auth = createAuth(c.env, c.get("db"));
  const res = await auth.handler(
    new Request(`${base}/api/auth/sign-in/social`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Origin: base },
      body: JSON.stringify({ provider, callbackURL: done, errorCallbackURL: done, disableRedirect: true }),
    }),
  );
  const data = (await res.json().catch(() => null)) as { url?: string; message?: string } | null;
  if (!res.ok || !data?.url) {
    return finish(c, target, { error: res.status === 404 ? "not_configured" : "start_failed" });
  }

  // Forward Better Auth's state cookie so the callback can verify it in this browser.
  for (const cookie of res.headers.getSetCookie()) c.header("Set-Cookie", cookie, { append: true });
  rememberFlow(c, challenge, target);
  return c.redirect(data.url, 302);
});
