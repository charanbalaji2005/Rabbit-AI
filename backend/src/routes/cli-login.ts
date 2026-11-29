import type { Context } from "hono";
import type { AppEnv } from "../env";
import { getSettings } from "../services/settings";
import { rememberFlow, validFlow } from "./mobile-oauth";

/**
 * GET /cli/login?challenge=…&redirect=http://127.0.0.1:<port>/callback
 *
 * The browser sign-in page the `rabbit` CLI opens, styled like the app's auth screen. Email
 * sign-in / sign-up (with the 6-digit code) run against Better Auth on this origin, so the
 * browser ends up with a session cookie; /auth/mobile/done then mints a one-time code for
 * the CLI. Google / GitHub go through /auth/mobile/:provider with the same challenge.
 */
export async function cliLogin(c: Context<AppEnv>) {
  const flow = validFlow(c.req.query("challenge"), c.req.query("redirect"));
  if (!flow || flow.target.startsWith("rabbitai:")) {
    return c.html(shell("Open this from the CLI", `<p class="lead">Run <code>rabbit login</code> in your terminal — it opens this page with a secure sign-in link.</p>`), 400);
  }
  rememberFlow(c, flow.challenge, flow.target);
  const settings = await getSettings(c.get("db"));
  const q = new URLSearchParams({ challenge: flow.challenge, redirect: flow.target }).toString();
  const cfg = {
    google: Boolean(c.env.GOOGLE_CLIENT_ID && c.env.GOOGLE_CLIENT_SECRET) ? `/auth/mobile/google?${q}` : null,
    github: Boolean(c.env.GITHUB_CLIENT_ID && c.env.GITHUB_CLIENT_SECRET) ? `/auth/mobile/github?${q}` : null,
    registrationOpen: settings.registrationOpen,
    resetRedirect: `${c.env.BETTER_AUTH_URL.replace(/\/+$/, "")}/reset-password`,
  };
  c.header("Cache-Control", "no-store");
  c.header("Referrer-Policy", "no-referrer");
  return c.html(shell("Sign in to the Rabbit AI CLI", FORM, cfg));
}

const GOOGLE_SVG = `<svg viewBox="0 0 48 48" width="20" height="20" aria-hidden="true"><path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/><path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/><path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/><path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/></svg>`;
const GITHUB_SVG = `<svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path fill="#181717" d="M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12"/></svg>`;
const ICON = {
  mail: `<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="5" width="18" height="14" rx="2"/><path d="m3 7 9 6 9-6"/></svg>`,
  lock: `<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/></svg>`,
  user: `<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0 1 16 0"/></svg>`,
  eye: `<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/></svg>`,
  arrow: `<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12h14M13 6l6 6-6 6"/></svg>`,
  login: `<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 3h4a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2h-4M10 17l5-5-5-5M15 12H3"/></svg>`,
  add: `<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="9" cy="8" r="4"/><path d="M2 21a7 7 0 0 1 14 0M19 8v6M16 11h6"/></svg>`,
};

const field = (id: string, type: string, placeholder: string, icon: string, autocomplete: string, eye = false) =>
  `<label class="pill"><span class="ico">${icon}</span><input id="${id}" type="${type}" placeholder="${placeholder}" autocomplete="${autocomplete}" required>${
    eye ? `<button type="button" class="eye" data-for="${id}" aria-label="Show password">${ICON.eye}</button>` : ""
  }</label>`;

const FORM = `
<div class="seg" role="tablist">
  <span class="thumb"></span>
  <button type="button" role="tab" data-mode="login" aria-selected="true">${ICON.login} Login</button>
  <button type="button" role="tab" data-mode="register" aria-selected="false">${ICON.add} Register</button>
</div>

<section id="v-login" class="view on">
  <h1>Welcome back</h1>
  <p class="lead">Sign in to connect your terminal.</p>
  <div class="err" role="alert"></div>
  <form id="f-login" novalidate>
    ${field("l-email", "email", "Email", ICON.mail, "email")}
    ${field("l-pass", "password", "Password", ICON.lock, "current-password", true)}
    <button type="button" class="link right" id="forgot">Forgot password?</button>
    <button class="cta" type="submit"><span>Log In</span><i>${ICON.arrow}</i></button>
  </form>
</section>

<section id="v-register" class="view">
  <h1>Create your account</h1>
  <p class="lead">Unlock your AI workspace.</p>
  <div class="err" role="alert"></div>
  <form id="f-register" novalidate>
    ${field("r-name", "text", "Full name", ICON.user, "name")}
    ${field("r-email", "email", "Email", ICON.mail, "email")}
    ${field("r-pass", "password", "Password (8+ characters)", ICON.lock, "new-password", true)}
    ${field("r-pass2", "password", "Confirm password", ICON.lock, "new-password", true)}
    <button class="cta" type="submit"><span>Create Account</span><i>${ICON.arrow}</i></button>
  </form>
</section>

<section id="v-code" class="view">
  <h1>Check your inbox</h1>
  <p class="lead">Enter the 6-digit code we sent to <b id="code-email"></b>.</p>
  <div class="err" role="alert"></div>
  <form id="f-code" novalidate>
    <label class="pill code"><input id="otp" inputmode="numeric" autocomplete="one-time-code" maxlength="6" placeholder="••••••" required></label>
    <button class="cta" type="submit"><span>Verify &amp; continue</span><i>${ICON.arrow}</i></button>
  </form>
  <p class="center"><button type="button" class="link" id="resend">Didn’t get it? Resend code</button></p>
</section>

<section id="v-done" class="view">
  <div class="tick">✓</div>
  <h1>You’re signed in</h1>
  <p class="lead">Handing you back to the terminal…</p>
</section>

<div id="social">
  <div class="or"><span></span>or<span></span></div>
  <div class="social">
    <a class="sbtn" id="g">${GOOGLE_SVG}<span>Google</span></a>
    <a class="sbtn" id="gh">${GITHUB_SVG}<span>GitHub</span></a>
  </div>
  <p class="agree">By continuing you agree to the Rabbit AI <b>Terms</b> and <b>Privacy Policy</b> (in the app under Settings).</p>
</div>`;

const SCRIPT = `
const C = window.__CFG;
const $ = (s) => document.querySelector(s);
let mode = "login", pending = null; // {email, password}
const views = ["login","register","code","done"];
function show(v) {
  views.forEach((n) => $("#v-" + n).classList.toggle("on", n === v));
  $("#social").style.display = (v === "login" || v === "register") ? "" : "none";
  $(".seg").style.display = (v === "login" || v === "register") ? "" : "none";
  document.querySelectorAll(".err").forEach((e) => { e.textContent = ""; e.classList.remove("on"); });
}
function err(msg) { const e = document.querySelector(".view.on .err"); e.textContent = msg; e.classList.remove("on"); void e.offsetWidth; e.classList.add("on"); }
function busy(form, on) { const b = form.querySelector(".cta"); b.disabled = on; b.classList.toggle("busy", on); }
document.querySelectorAll(".seg button").forEach((b) => b.onclick = () => {
  mode = b.dataset.mode;
  document.querySelectorAll(".seg button").forEach((x) => x.setAttribute("aria-selected", String(x === b)));
  $(".seg").dataset.mode = mode;
  show(mode);
});
document.querySelectorAll(".eye").forEach((b) => b.onclick = () => { const i = document.getElementById(b.dataset.for); i.type = i.type === "password" ? "text" : "password"; });
if (!C.registrationOpen) { $('[data-mode="register"]').disabled = true; $('[data-mode="register"]').title = "New sign-ups are closed right now."; }
if (C.google) $("#g").href = C.google; else { $("#g").classList.add("off"); $("#g").title = "Google sign-in isn’t set up yet"; }
if (C.github) $("#gh").href = C.github; else { $("#gh").classList.add("off"); $("#gh").title = "GitHub sign-in isn’t set up yet"; }
document.querySelectorAll(".sbtn").forEach((a) => a.addEventListener("click", (e) => { if (a.classList.contains("off")) { e.preventDefault(); err(a.title); } else a.classList.add("busy"); }));

async function post(path, body) {
  const r = await fetch(path, { method: "POST", credentials: "same-origin", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
  let j = {}; try { j = await r.json(); } catch {}
  return { ok: r.ok, status: r.status, code: j.code, message: j.message || j.error };
}
const EMAIL = /^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$/;
function finish() { show("done"); setTimeout(() => { location.href = "/auth/mobile/done"; }, 450); }

$("#f-login").onsubmit = async (e) => {
  e.preventDefault();
  const email = $("#l-email").value.trim().toLowerCase(), password = $("#l-pass").value;
  if (!EMAIL.test(email)) return err("Enter a valid email address.");
  if (!password) return err("Enter your password.");
  busy(e.target, true);
  const r = await post("/api/auth/sign-in/email", { email, password });
  busy(e.target, false);
  if (r.ok) return finish();
  if (r.code === "EMAIL_NOT_VERIFIED") { pending = { email, password }; $("#code-email").textContent = email; show("code"); return; }
  err(r.status === 401 ? "Wrong email or password." : r.message || "Couldn’t sign in. Try again.");
};
$("#f-register").onsubmit = async (e) => {
  e.preventDefault();
  const name = $("#r-name").value.trim(), email = $("#r-email").value.trim().toLowerCase(), password = $("#r-pass").value;
  if (!name) return err("Enter your name.");
  if (!EMAIL.test(email)) return err("Enter a valid email address.");
  if (password.length < 8) return err("Use at least 8 characters for your password.");
  if (password !== $("#r-pass2").value) return err("Passwords don’t match.");
  busy(e.target, true);
  const r = await post("/api/auth/sign-up/email", { name, email, password });
  busy(e.target, false);
  if (!r.ok) return err(r.code === "USER_ALREADY_EXISTS" || /exist/i.test(r.message || "") ? "An account with this email already exists. Log in instead." : r.message || "Couldn’t create your account.");
  pending = { email, password }; $("#code-email").textContent = email; show("code");
};
$("#f-code").onsubmit = async (e) => {
  e.preventDefault();
  const otp = $("#otp").value.trim();
  if (!/^\\d{6}$/.test(otp)) return err("Enter the 6 digits from the email.");
  busy(e.target, true);
  const r = await post("/api/auth/email-otp/verify-email", { email: pending.email, otp });
  if (!r.ok) { busy(e.target, false); return err(r.message || "That code didn’t work."); }
  // Verifying signs you in; sign in explicitly too in case the server didn't.
  await post("/api/auth/sign-in/email", pending);
  finish();
};
$("#resend").onclick = async () => {
  const r = await post("/api/auth/email-otp/send-verification-otp", { email: pending.email, type: "email-verification" });
  err(r.ok ? "New code sent." : r.message || "Couldn’t send a new code yet.");
};
$("#forgot").onclick = async () => {
  const email = $("#l-email").value.trim().toLowerCase();
  if (!EMAIL.test(email)) return err("Enter your email above first, then tap Forgot password.");
  await post("/api/auth/request-password-reset", { email, redirectTo: C.resetRedirect });
  err("If an account exists for " + email + ", a reset link is on its way.");
};
const p = new URLSearchParams(location.search).get("mode"); if (p === "register" && C.registrationOpen) $('[data-mode="register"]').click();
`;

const CSS = `
:root{--ink:#121214;--muted:#5e5c58;--border:#e6e5e2;--raised:#f2f2f0;--danger:#c8372d;--indigo:#6366f1;--purple:#a855f7;--teal:#2dd4bf;--violet:#9b6bff}
*{box-sizing:border-box}html,body{margin:0}
body{font-family:Manrope,system-ui,sans-serif;background:#000;color:var(--ink);min-height:100vh;-webkit-font-smoothing:antialiased}
.wrap{max-width:480px;margin:0 auto;min-height:100vh;display:flex;flex-direction:column}
header{color:#fff;padding:22px 24px 0;position:relative;overflow:hidden;height:270px}
.top{display:flex;align-items:center;gap:10px;font-weight:700;font-size:17px;letter-spacing:-.3px}
.top .tag{margin-left:auto;font-size:12px;font-weight:700;color:#000;background:#fff;border-radius:999px;padding:7px 14px;box-shadow:0 0 16px rgba(168,85,247,.45)}
.hello{margin-top:22px;font-size:34px;font-weight:700;letter-spacing:-1px;background:linear-gradient(90deg,#fff,#c9c3ff,#9ff3e8,#fff);background-size:300% 100%;-webkit-background-clip:text;background-clip:text;color:transparent;animation:shine 6s linear infinite}
.sub{font-size:20px;font-weight:300;color:rgba(255,255,255,.85);margin-top:2px}
@keyframes shine{to{background-position:-300% 0}}
.dome{position:absolute;left:50%;top:150px;width:min(130vw,560px);aspect-ratio:1;transform:translateX(-50%);border-radius:50%;background:radial-gradient(circle at 50% 30%,#0f2a2a,#050707 60%);animation:rise .9s cubic-bezier(.2,.9,.3,1.2) both}
.dome::before{content:"";position:absolute;inset:-2px;border-radius:50%;padding:2px;background:conic-gradient(from 210deg,transparent 0 8%,#2ee6c9 18%,#7fe8d2 28%,#9b6bff 40%,transparent 52% 100%);-webkit-mask:linear-gradient(#000 0 0) content-box,linear-gradient(#000 0 0);-webkit-mask-composite:xor;mask-composite:exclude;filter:drop-shadow(0 0 10px rgba(46,230,201,.6));animation:spin 14s linear infinite}
@keyframes spin{to{transform:rotate(360deg)}}@keyframes rise{from{transform:translate(-50%,60px);opacity:0}}
main{background:#fff;border-radius:32px 32px 0 0;margin-top:-34px;padding:24px 24px 32px;position:relative;flex:1;animation:sheet .7s .1s cubic-bezier(.2,.9,.3,1) both}
@keyframes sheet{from{transform:translateY(60px);opacity:0}}
.seg{position:relative;display:grid;grid-template-columns:1fr 1fr;background:var(--raised);border:1px solid var(--border);border-radius:999px;padding:5px;margin-bottom:26px}
.seg .thumb{position:absolute;top:5px;bottom:5px;left:5px;width:calc(50% - 5px);border-radius:999px;background:#121214;box-shadow:0 6px 18px rgba(0,0,0,.18);transition:transform .45s cubic-bezier(.3,1.4,.5,1)}
.seg[data-mode=register] .thumb{transform:translateX(100%)}
.seg button{position:relative;z-index:1;border:0;background:none;font:600 16px Manrope,sans-serif;padding:12px 0;border-radius:999px;cursor:pointer;color:var(--ink);display:flex;align-items:center;justify-content:center;gap:8px;transition:color .3s}
.seg button[aria-selected=true]{color:#fff}.seg button:disabled{opacity:.4;cursor:not-allowed}
.view{display:none}.view.on{display:block;animation:in .45s cubic-bezier(.2,.9,.3,1) both}
@keyframes in{from{opacity:0;transform:translateX(18px)}}
h1{font-size:32px;font-weight:600;letter-spacing:-1px;margin:0}
.lead{color:var(--muted);margin:6px 0 20px;line-height:1.5}
form{display:grid;gap:14px}
.pill{display:flex;align-items:center;border:1px solid var(--border);border-radius:999px;padding:0 8px 0 20px;height:56px;background:#fff;transition:border-color .2s,box-shadow .2s}
.pill:focus-within{border-color:var(--ink);box-shadow:0 0 0 4px rgba(99,102,241,.12)}
.pill .ico{display:flex;color:var(--ink);margin-right:12px}
.pill input{flex:1;border:0;outline:0;font:500 16px Manrope,sans-serif;color:var(--ink);background:none;min-width:0}
.pill input::placeholder{color:#8a8884}
.pill.code input{text-align:center;letter-spacing:12px;font-size:24px;font-weight:700}
.eye{border:0;background:none;color:var(--ink);padding:10px;cursor:pointer;display:flex;border-radius:999px}.eye:hover{background:var(--raised)}
.link{border:0;background:none;font:600 14px Manrope,sans-serif;color:var(--ink);cursor:pointer;padding:4px 2px;text-decoration:underline;text-decoration-color:rgba(18,18,20,.25);text-underline-offset:4px}
.link:hover{color:var(--purple)}.right{justify-self:end;margin-top:-6px}.center{text-align:center}
.cta{position:relative;height:56px;border:0;border-radius:999px;color:#fff;font:600 18px Manrope,sans-serif;cursor:pointer;background:linear-gradient(90deg,var(--indigo),var(--purple) 55%,var(--teal));background-size:160% 100%;box-shadow:0 10px 30px rgba(168,85,247,.35),inset 0 1px 0 rgba(255,255,255,.35);display:flex;align-items:center;justify-content:center;transition:transform .15s,background-position .5s,box-shadow .3s;margin-top:4px}
.cta:hover{background-position:100% 0;box-shadow:0 14px 36px rgba(168,85,247,.45)}.cta:active{transform:scale(.97)}
.cta i{position:absolute;right:10px;width:38px;height:38px;border-radius:50%;display:flex;align-items:center;justify-content:center;background:rgba(255,255,255,.22);border:1px solid rgba(255,255,255,.45)}
.cta.busy span{opacity:0}.cta.busy::after{content:"";position:absolute;width:22px;height:22px;border-radius:50%;border:2.4px solid rgba(255,255,255,.4);border-top-color:#fff;animation:spin .8s linear infinite}
.cta:disabled{cursor:progress}
.err{display:none;background:rgba(200,55,45,.08);color:var(--danger);border-radius:14px;padding:10px 14px;font-size:14px;margin-bottom:12px}
.err.on{display:block;animation:shake .4s}
@keyframes shake{20%,60%{transform:translateX(-6px)}40%,80%{transform:translateX(6px)}}
.or{display:grid;grid-template-columns:1fr auto 1fr;gap:14px;align-items:center;color:var(--muted);margin:22px 12% 18px}.or span{height:1px;background:var(--border)}
.social{display:grid;grid-template-columns:1fr 1fr;gap:12px}
.sbtn{height:54px;border:1px solid var(--border);border-radius:999px;display:flex;align-items:center;justify-content:center;gap:10px;color:var(--ink);text-decoration:none;font-weight:600;transition:background .2s,transform .15s;cursor:pointer}
.sbtn:hover{background:var(--raised)}.sbtn:active{transform:scale(.97)}.sbtn.off{opacity:.45}.sbtn.busy{opacity:.6;pointer-events:none}
.agree{text-align:center;color:var(--muted);font-size:13px;line-height:1.6;margin:18px 0 0}.agree a{color:var(--ink);font-weight:600;text-underline-offset:3px;text-decoration-color:rgba(18,18,20,.35)}
.tick{width:72px;height:72px;border-radius:50%;margin:8px 0 18px;display:flex;align-items:center;justify-content:center;color:#fff;font-size:34px;background:conic-gradient(from 200deg,#8b5cf6,#6366f1,#a855f7,#2dd4bf,#8b5cf6);box-shadow:0 0 40px rgba(139,92,246,.5);animation:pop .5s cubic-bezier(.3,1.6,.5,1) both}
@keyframes pop{from{transform:scale(.3);opacity:0}}
code{background:var(--raised);padding:2px 8px;border-radius:8px}
@media (min-width:760px){body{background:radial-gradient(1200px 600px at 50% -10%,#1b1430,#000 60%)}.wrap{min-height:auto;margin:40px auto;border-radius:40px;overflow:hidden;border:1px solid #2a2a2e;box-shadow:0 40px 120px rgba(0,0,0,.6)}main{border-radius:32px}}
@media (prefers-reduced-motion:reduce){*{animation:none!important;transition:none!important}}
`;

function shell(title: string, body: string, cfg?: unknown): string {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${title} · Rabbit AI</title>
<link rel="preconnect" href="https://fonts.googleapis.com"><link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link href="https://fonts.googleapis.com/css2?family=Manrope:wght@300;400;500;600;700&display=swap" rel="stylesheet">
<style>${CSS}</style></head><body>
<div class="wrap">
  <header>
    <div class="top"><span>(\\(\\</span> Rabbit AI <span class="tag">CLI sign-in</span></div>
    <div class="hello">Brilliance.</div>
    <div class="sub">Your terminal, connected.</div>
    <div class="dome"></div>
  </header>
  <main>${body}</main>
</div>
${cfg ? `<script>window.__CFG=${JSON.stringify(cfg).replace(/</g, "\\u003c")};${SCRIPT}</script>` : ""}
</body></html>`;
}
