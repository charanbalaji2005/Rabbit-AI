import { betterAuth } from "better-auth";
import { drizzleAdapter } from "better-auth/adapters/drizzle";
import { bearer } from "better-auth/plugins";
import type { DB } from "./db/client";
import { account, session, user, verification } from "./db/schema";
import type { Env } from "./env";
import { sendEmail } from "./lib/email";

export function allowedOrigins(env: Env): string[] {
  return env.ALLOWED_ORIGINS.split(",").map((o) => o.trim()).filter(Boolean);
}

/**
 * Better Auth with email/password, Google and the bearer plugin. The Flutter app sends
 * `Authorization: Bearer <session token>`; tokens are stored in the device keychain.
 */
export function createAuth(env: Env, db: DB) {
  return betterAuth({
    appName: "Rabbit AI",
    secret: env.BETTER_AUTH_SECRET,
    baseURL: env.BETTER_AUTH_URL,
    basePath: "/api/auth",
    database: drizzleAdapter(db, { provider: "pg", schema: { user, session, account, verification } }),
    trustedOrigins: [...allowedOrigins(env), env.BETTER_AUTH_URL],
    emailAndPassword: {
      enabled: true,
      minPasswordLength: 8,
      maxPasswordLength: 128,
      autoSignIn: true,
      sendResetPassword: async ({ user: u, url }) => {
        await sendEmail(env, u.email, "Reset your Rabbit AI password",
          `<p>Hi ${escapeHtml(u.name)},</p><p>Use this link to choose a new password. It expires in one hour.</p><p><a href="${url}">Reset password</a></p><p>If you didn't ask for this, you can ignore this email.</p>`);
      },
    },
    socialProviders: env.GOOGLE_CLIENT_ID && env.GOOGLE_CLIENT_SECRET
      ? { google: { clientId: env.GOOGLE_CLIENT_ID, clientSecret: env.GOOGLE_CLIENT_SECRET } }
      : {},
    account: { accountLinking: { enabled: true, trustedProviders: ["google"] } },
    session: { expiresIn: 60 * 60 * 24 * 30, updateAge: 60 * 60 * 24 },
    rateLimit: { enabled: true, window: 60, max: 30 },
    plugins: [bearer()],
  });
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
