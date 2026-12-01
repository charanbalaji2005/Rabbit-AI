import { betterAuth, type BetterAuthOptions } from "better-auth";
import { drizzleAdapter } from "better-auth/adapters/drizzle";
import { bearer, emailOTP } from "better-auth/plugins";
import type { DB } from "./db/client";
import { account, session, user, verification } from "./db/schema";
import type { Env } from "./env";
import { sendMail } from "./lib/email";
import { otpEmail, resetPasswordEmail, welcomeEmail } from "./lib/email-templates";
import { recordDelivery } from "./lib/email-delivery";

export function allowedOrigins(env: Env): string[] {
  return env.ALLOWED_ORIGINS.split(",").map((o) => o.trim()).filter(Boolean);
}

/**
 * Better Auth with email/password, Google and the bearer plugin. The Flutter app sends
 * `Authorization: Bearer <session token>`; tokens are stored in the device keychain.
 */
export function createAuth(env: Env, db: DB) {
  return betterAuth({
    ...authOptions(env),
    database: drizzleAdapter(db, { provider: "pg", schema: { user, session, account, verification } }),
  });
}

/** Everything except the database, so tests can run the real config on an in-memory adapter. */
export function authOptions(env: Env) {
  return {
    appName: "Rabbit AI",
    secret: env.BETTER_AUTH_SECRET,
    baseURL: env.BETTER_AUTH_URL,
    basePath: "/api/auth",
    trustedOrigins: [...allowedOrigins(env), env.BETTER_AUTH_URL],
    emailAndPassword: {
      enabled: true,
      minPasswordLength: 8,
      maxPasswordLength: 128,
      autoSignIn: true,
      // With EMAIL_VERIFICATION=required, email + password accounts must confirm a 6-digit code
      // before they get a session. Off by default until email can reach any address (verified domain).
      requireEmailVerification: verificationRequired(env),
      sendResetPassword: async ({ user: u, url }) => {
        const m = resetPasswordEmail(u.name, url);
        await sendMail(env, { to: u.email, ...m, tags: [{ name: "type", value: "password_reset" }] });
      },
    },
    emailVerification: {
      sendOnSignUp: verificationRequired(env),
      // Existing unverified accounts get a fresh code when they try to sign in.
      sendOnSignIn: verificationRequired(env),
      // Verifying the code signs the user in, so sign-up continues straight into the app.
      autoSignInAfterVerification: true,
      afterEmailVerification: async (u) => {
        await sendWelcome(env, u);
      },
    },
    databaseHooks: {
      user: {
        create: {
          // Google/GitHub accounts arrive already verified and are welcomed now; with verification off,
          // everyone is welcomed at sign-up (with it on, email accounts are welcomed after the code).
          after: async (u) => {
            if (u.emailVerified || !verificationRequired(env)) await sendWelcome(env, u);
          },
        },
      },
    },
    socialProviders: {
      ...(env.GOOGLE_CLIENT_ID && env.GOOGLE_CLIENT_SECRET
        ? { google: { clientId: env.GOOGLE_CLIENT_ID, clientSecret: env.GOOGLE_CLIENT_SECRET } }
        : {}),
      // GitHub uses the browser flow in routes/mobile-oauth.ts (callback: /api/auth/callback/github).
      ...(env.GITHUB_CLIENT_ID && env.GITHUB_CLIENT_SECRET
        ? { github: { clientId: env.GITHUB_CLIENT_ID, clientSecret: env.GITHUB_CLIENT_SECRET } }
        : {}),
    },
    account: { accountLinking: { enabled: true, trustedProviders: ["google", "github"] } },
    session: { expiresIn: 60 * 60 * 24 * 30, updateAge: 60 * 60 * 24 },
    rateLimit: { enabled: true, window: 60, max: 30 },
    // Rate limits are per client IP. Render and Cloudflare Workers sit behind Cloudflare, which sets these
    // single-value headers itself (a client can't spoof them). X-Forwarded-For isn't listed: on Render it
    // holds several hops, so Better Auth would skip it and lump every user into one shared bucket.
    advanced: { ipAddress: { ipAddressHeaders: authIpHeaders(env) } },
    plugins: [
      bearer(),
      emailOTP({
        otpLength: 6,
        expiresIn: 600,
        allowedAttempts: 5,
        storeOTP: "hashed",
        // Replaces Better Auth's link-based verification with a code, on sign-up and sign-in.
        overrideDefaultEmailVerification: true,
        disableSignUp: true,
        rateLimit: { window: 60, max: 3 },
        sendVerificationOTP: async ({ email, otp, type }) => {
          const m = otpEmail(otp, type);
          try {
            // High priority: mail clients surface it first, and some providers fast-track it.
            await sendMail(env, {
              to: email, ...m,
              headers: { "X-Priority": "1", Importance: "high", "X-Entity-Ref-ID": crypto.randomUUID() },
              tags: [{ name: "type", value: `otp_${type.replace(/-/g, "_")}` }],
            });
            recordDelivery(email, { ok: true });
          } catch (e) {
            // Better Auth swallows this error, so record it for the app's verify screen to show.
            recordDelivery(email, { ok: false, error: e });
            console.error("verification code email failed", e instanceof Error ? e.message : e);
            throw e;
          }
        },
      }),
    ],
  } satisfies Omit<BetterAuthOptions, "database">;
}

/** EMAIL_VERIFICATION=required turns the sign-up email code on; anything else (default) leaves it off. */
export const verificationRequired = (env: Env) => env.EMAIL_VERIFICATION?.trim().toLowerCase() === "required";

export const DEFAULT_IP_HEADERS = ["cf-connecting-ip", "true-client-ip", "x-real-ip"];

/** Client-IP headers, most trusted first. Override with AUTH_IP_HEADERS (comma-separated) for other hosts. */
export function authIpHeaders(env: Env): string[] {
  const custom = (env.AUTH_IP_HEADERS ?? "").split(",").map((h) => h.trim().toLowerCase()).filter(Boolean);
  return custom.length ? custom : DEFAULT_IP_HEADERS;
}

export function escapeHtml(s: string): string {
  return s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);
}

/** Minimal page the reset email lands on (Better Auth redirects here with ?token=). */
export function resetPasswordPage(token: string | undefined, error: string | undefined): string {
  const body = error || !token
    ? `<h1>Link expired</h1><p>Request a new reset link from the Rabbit AI app.</p>`
    : `<h1>Choose a new password</h1>
<form id="f"><input id="p" type="password" minlength="8" maxlength="128" placeholder="New password" required autocomplete="new-password">
<input id="c" type="password" placeholder="Confirm password" required autocomplete="new-password">
<button>Save new password</button><p id="m" role="status"></p></form>
<script>
const t=${JSON.stringify(token)};
document.getElementById('f').onsubmit=async e=>{e.preventDefault();const p=document.getElementById('p').value,m=document.getElementById('m');
if(p!==document.getElementById('c').value){m.textContent='Passwords don\\u2019t match.';return}
const r=await fetch('/api/auth/reset-password',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({newPassword:p,token:t})});
m.textContent=r.ok?'Password updated. Return to the app and log in.':'This link has expired. Request a new one in the app.';if(r.ok)e.target.querySelector('button').disabled=true}
</script>`;
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Rabbit AI · Reset password</title>
<style>body{font-family:system-ui,sans-serif;background:#f5f5f4;color:#0a0a0a;display:grid;place-items:center;min-height:100vh;margin:0}
main{background:#fff;border:1px solid #e7e5e4;border-radius:24px;padding:32px;max-width:360px;width:calc(100% - 48px)}
h1{font-size:22px;margin:0 0 16px}input{display:block;width:100%;box-sizing:border-box;margin:0 0 12px;padding:14px 16px;border:1px solid #d6d3d1;border-radius:999px;font-size:15px}
button{width:100%;padding:14px;border:0;border-radius:999px;background:#000;color:#fff;font-size:15px;cursor:pointer}p{color:#57534e}</style></head>
<body><main>${body}</main></body></html>`;
}

/** Welcome email. Never blocks sign-up: a delivery problem is logged, not shown to the user. */
async function sendWelcome(env: Env, u: { id: string; name: string; email: string }) {
  try {
    const m = welcomeEmail(u.name, env.APP_URL);
    await sendMail(env, { to: u.email, ...m, tags: [{ name: "type", value: "welcome" }] }, `welcome-${u.id}`);
  } catch (e) {
    console.error("welcome email failed", e instanceof Error ? e.message : e);
  }
}
