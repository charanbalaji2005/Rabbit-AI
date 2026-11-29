// Account sign-in for the CLI: browser OAuth (Google / GitHub via the website's OAuth client),
// email + password with emailed code, and account creation.
import { spawn } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { createServer } from "node:http";
import { platform } from "node:process";
import * as config from "./config.mjs";
import { ApiError, json, request } from "./api.mjs";
import { brand, c, fail, gradient, info, ok, prompt, secret, select, spinner, warn } from "./ui.mjs";

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const b64url = (buf) => buf.toString("base64").replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

export function openBrowser(url) {
  const [cmd, args] = platform === "win32" ? ["rundll32", ["url.dll,FileProtocolHandler", url]]
    : platform === "darwin" ? ["open", [url]]
    : ["xdg-open", [url]];
  try {
    spawn(cmd, args, { stdio: "ignore", detached: true }).on("error", () => {}).unref();
  } catch { /* the URL is printed too */ }
}

const PAGE = (title, body, good) => `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Rabbit AI CLI</title>
<style>body{font-family:system-ui,sans-serif;background:#0a0a0b;color:#f5f5f4;display:grid;place-items:center;min-height:100vh;margin:0;text-align:center}
main{max-width:420px;padding:40px 32px;border-radius:28px;background:#141416;border:1px solid #2a2a2e}
.orb{width:72px;height:72px;margin:0 auto 20px;border-radius:50%;background:${good ? "conic-gradient(from 200deg,#8b5cf6,#6366f1,#a855f7,#2dd4bf,#8b5cf6)" : "#3f1d1d"};box-shadow:0 0 48px ${good ? "#8b5cf680" : "#ef444460"}}
h1{font-size:22px;margin:0 0 10px}p{color:#a8a29e;margin:0;line-height:1.5}code{color:#2dd4bf}</style></head>
<body><main><div class="orb"></div><h1>${title}</h1><p>${body}</p></main></body></html>`;

const escapeHtml = (t) => String(t).replace(/[&<>"']/g, (ch) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[ch]);

const ERRORS = {
  not_configured: "This sign-in method isn’t set up on the server yet.",
  access_denied: "Sign-in was cancelled in the browser.",
  email_not_found: "That account has no verified email address.",
  expired: "The sign-in took too long. Try again.",
  no_session: "The browser didn’t finish signing in. Try again.",
  start_failed: "The server couldn’t start sign-in. Try again.",
  // Better Auth / provider errors forwarded by the server.
  state_mismatch: "The sign-in session didn’t match (blocked cookies or an old tab). Close the tab and run rabbit login again.",
  please_restart_the_process: "The sign-in expired in the browser. Run rabbit login again.",
  invalid_code: "Google/GitHub rejected the sign-in code. Run rabbit login again.",
  no_code: "The provider didn’t return a sign-in code. Run rabbit login again.",
  unable_to_get_user_info: "Couldn’t read your profile from the provider. Check the server’s OAuth client settings.",
  account_not_linked: "An account with this email exists but isn’t linked to this provider. Sign in with email instead.",
  unable_to_link_account: "Couldn’t link this provider to your existing account. Sign in with email instead.",
  signup_disabled: "New sign-ups are turned off on this server.",
  redirect_uri_mismatch: "The server’s OAuth callback URL isn’t registered with the provider.",
};

/** Friendly text for an error code; unknown codes are shown as-is so they can be reported. */
const explain = (code) => ERRORS[code] ?? (code ? `Sign-in didn’t finish (error: ${String(code).slice(0, 60)}). Try again, or use email sign-in.` : "Sign-in didn’t finish. Try again.");

/** Opens the website's Google/GitHub sign-in in the browser and waits for the loopback callback. */
export async function browserLogin(provider) {
  const verifier = b64url(randomBytes(48));
  const challenge = b64url(createHash("sha256").update(verifier).digest());

  let resolveResult;
  const result = new Promise((r) => { resolveResult = r; });
  const srv = createServer((req, res) => {
    const url = new URL(req.url ?? "/", "http://127.0.0.1");
    if (url.pathname !== "/callback") { res.writeHead(404).end(); return; }
    const code = url.searchParams.get("code");
    const error = url.searchParams.get("error");
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    res.end(code
      ? PAGE("You’re signed in", "Return to your terminal — <code>rabbit</code> is ready.", true)
      : PAGE("Sign-in didn’t finish", escapeHtml(explain(error)), false));
    resolveResult({ code, error });
  });
  await new Promise((r, j) => srv.listen(0, "127.0.0.1", r).on("error", j));
  const port = srv.address().port;
  const params = new URLSearchParams({ challenge, redirect: `http://127.0.0.1:${port}/callback` });
  // "web" = the Rabbit AI sign-in page (email, sign-up, Google, GitHub); otherwise straight to the provider.
  const url = provider === "web" ? `${config.server()}/cli/login?${params}` : `${config.server()}/auth/mobile/${provider}?${params}`;

  const name = { web: "Rabbit AI", google: "Google", github: "GitHub" }[provider];
  info(`Opening ${name} sign-in in your browser…`);
  console.log(c.dim(`  If it doesn’t open, visit:\n  ${url}\n`));
  openBrowser(url);

  const stop = spinner(`waiting for you to sign in (Ctrl+C to cancel)`);
  const timeout = new Promise((r) => setTimeout(() => r({ error: "expired" }), 5 * 60_000).unref());
  let out;
  try {
    out = await Promise.race([result, timeout]);
  } finally {
    stop();
    srv.close();
    srv.closeAllConnections?.();
  }
  if (out.error || !out.code) fail(explain(out.error));

  const { token } = await json("/auth/mobile/exchange", { method: "POST", body: { code: out.code, verifier } });
  return finishLogin(token);
}

async function finishLogin(token) {
  if (!token) fail("Signed in, but the server didn’t return a session. Try again.");
  const s = await json("/api/auth/get-session", { token });
  if (!s?.user) fail("Couldn’t load your account. Try again.");
  config.save({ session: { token, user: { id: s.user.id, name: s.user.name, email: s.user.email } } });
  ok(`Signed in as ${gradient(s.user.name || s.user.email)} ${c.dim(`<${s.user.email}>`)}`);
  return s.user;
}

/** Reads the session token from a Better Auth response (bearer plugin header, or JSON body). */
async function tokenFrom(res) {
  const header = res.headers.get("set-auth-token");
  const body = await res.json().catch(() => ({}));
  return header ?? body?.token ?? null;
}

async function verifyCode(email) {
  info(`We emailed a 6-digit code to ${c.bold(email)}.`);
  for (let attempt = 0; attempt < 5; attempt++) {
    const code = (await prompt(`${brand("?")} Code ${c.dim("(r = resend)")}: `))?.trim();
    if (code === null || code === undefined) fail("Cancelled.");
    if (code.toLowerCase() === "r") {
      await request("/api/auth/email-otp/send-verification-otp", { method: "POST", body: { email, type: "email-verification" } });
      ok("New code sent.");
      continue;
    }
    if (!/^\d{6}$/.test(code)) { warn("Enter the 6 digits from the email."); continue; }
    try {
      const res = await request("/api/auth/email-otp/verify-email", { method: "POST", body: { email, otp: code } });
      const token = await tokenFrom(res);
      if (token) return finishLogin(token);
      ok("Email verified. Sign in with your password to continue.");
      return null;
    } catch (e) {
      if (e instanceof ApiError && e.status < 500) { warn(e.message || "That code didn’t work."); continue; }
      throw e;
    }
  }
  fail("Too many attempts. Run `rabbit login` to get a new code.");
}

async function askEmail(initial) {
  for (;;) {
    const v = (await prompt(`${brand("?")} Email: `, { initial }))?.trim().toLowerCase();
    if (v === null || v === undefined) fail("Cancelled.");
    if (EMAIL.test(v)) return v;
    warn("Enter a valid email address.");
  }
}

export async function emailLogin() {
  const email = await askEmail();
  const password = await secret(`${brand("?")} Password: `);
  if (!password) fail("Cancelled.");
  const stop = spinner("signing in");
  try {
    const res = await request("/api/auth/sign-in/email", { method: "POST", body: { email, password } });
    stop();
    return finishLogin(await tokenFrom(res));
  } catch (e) {
    stop();
    if (e instanceof ApiError && e.code === "EMAIL_NOT_VERIFIED") {
      warn("Your email isn’t verified yet.");
      return (await verifyCode(email)) ?? emailLoginWith(email, password);
    }
    if (e instanceof ApiError && e.status === 401) fail("Wrong email or password. Forgot it? Reset it in the Rabbit AI app.");
    throw e;
  }
}

async function emailLoginWith(email, password) {
  const res = await request("/api/auth/sign-in/email", { method: "POST", body: { email, password } });
  return finishLogin(await tokenFrom(res));
}

export async function signup() {
  console.log(`\n${gradient("Create your Rabbit AI account")}\n`);
  const name = (await prompt(`${brand("?")} Full name: `))?.trim();
  if (!name) fail("Cancelled.");
  const email = await askEmail();
  let password;
  for (;;) {
    password = await secret(`${brand("?")} Password ${c.dim("(8+ characters)")}: `);
    if (password === null) fail("Cancelled.");
    if (password.length < 8 || password.length > 128) { warn("Use 8 to 128 characters."); continue; }
    const again = await secret(`${brand("?")} Confirm password: `);
    if (again === null) fail("Cancelled.");
    if (again === password) break;
    warn("Passwords don’t match. Try again.");
  }
  console.log(c.dim("By creating an account you agree to the Terms and Privacy Policy."));
  const stop = spinner("creating your account");
  let res;
  try {
    res = await request("/api/auth/sign-up/email", { method: "POST", body: { name, email, password } });
  } catch (e) {
    stop();
    if (e instanceof ApiError && (e.code === "USER_ALREADY_EXISTS" || /exist/i.test(e.message))) {
      fail("An account with this email already exists. Run `rabbit login` instead.");
    }
    throw e;
  }
  stop();
  const token = await tokenFrom(res);
  if (token) return finishLogin(token);
  ok("Account created.");
  return (await verifyCode(email)) ?? emailLoginWith(email, password);
}

/** The login menu. `method` skips it: web | google | github | email | signup. */
export async function login(method) {
  const choice = method ?? await select("How do you want to sign in?", [
    { label: "Sign in with your browser", value: "web", hint: "recommended · Rabbit AI website" },
    { label: "Continue with Google", value: "google", hint: "opens your browser" },
    { label: "Continue with GitHub", value: "github", hint: "opens your browser" },
    { label: "Email and password", value: "email", hint: "right here in the terminal" },
    { label: "Create a new account", value: "signup", hint: "free · in the terminal" },
  ]);
  if (!choice) fail("Cancelled.");
  if (choice === "web" || choice === "google" || choice === "github") return browserLogin(choice);
  if (choice === "email") return emailLogin();
  if (choice === "signup") return signup();
  fail(`Unknown sign-in method “${choice}”. Use web, google, github, email or signup.`);
}

export async function logout() {
  const token = config.sessionToken();
  if (!token) return warn("You’re not signed in.");
  try {
    await request("/api/auth/sign-out", { method: "POST", token, body: {} });
  } catch { /* still forget it locally */ }
  const who = config.load().session?.user;
  config.save({ session: undefined });
  ok(`Signed out${who?.email ? ` of ${who.email}` : ""}. See you soon ${brand("(\\(\\")}`);
}
