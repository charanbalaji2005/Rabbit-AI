import { and, asc, eq, inArray } from "drizzle-orm";
import type { Context } from "hono";
import { Hono } from "hono";
import { cors } from "hono/cors";
import { escapeHtml } from "../auth";
import type { DB } from "../db/client";
import { conversations, messages, user } from "../db/schema";
import type { AppEnv } from "../env";
import { HttpError } from "../lib/errors";

/** Minimal, safe Markdown → HTML for shared chats (everything is escaped first). */
export function renderMarkdown(src: string): string {
  const blocks = src.replace(/\n\n<attachment name="([^"]*)">[\s\S]*?<\/attachment>/g, "\n\n📎 $1").split(/```/);
  return blocks.map((b, i) => {
    if (i % 2 === 1) {
      const lang = /^([\w+-]*)\n/.exec(b)?.[1] ?? "";
      const body = b.replace(/^[\w+-]*\n/, "");
      return `<div class="code"><div class="code-bar"><span>${escapeHtml(lang || "code")}</span><button class="copy" type="button">Copy</button></div><pre><code>${escapeHtml(body)}</code></pre></div>`;
    }
    return escapeHtml(b)
      .replace(/`([^`\n]+)`/g, "<code>$1</code>")
      .replace(/\*\*([^*\n]+)\*\*/g, "<strong>$1</strong>")
      .replace(/(^|[^*\w])\*([^*\n]+)\*(?![*\w])/g, "$1<em>$2</em>")
      .replace(/^#{1,3} (.+)$/gm, "<h3>$1</h3>")
      .replace(/^[-*] (.+)$/gm, "<li>$1</li>")
      .replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '<a href="$2" rel="nofollow noopener" target="_blank">$1</a>')
      .replace(/\n/g, "<br>")
      // Block elements already break lines; drop the extra <br> after them.
      .replace(/(<\/li>|<\/h3>)<br>/g, "$1");
  }).join("");
}

const TOKEN = /^[\w-]{12,64}$/;
const MAX_MESSAGES = 400;

export interface SharedChat {
  title: string;
  provider: string;
  model: string;
  sharedAt: Date | null;
  sharedBy: string;
  messages: { id: string; role: string; content: string; model: string | null; createdAt: Date }[];
}

/** Loads a shared chat by its public token. Locked chats are never shared. Only the owner's first name is exposed. */
export async function loadSharedChat(db: DB, token: string): Promise<SharedChat | null> {
  if (!TOKEN.test(token)) return null;
  const [row] = await db.select({ conv: conversations, name: user.name }).from(conversations)
    .innerJoin(user, eq(user.id, conversations.userId))
    .where(and(eq(conversations.shareToken, token), eq(conversations.locked, false), eq(user.banned, false))).limit(1);
  if (!row) return null;
  const rows = await db.select({ id: messages.id, role: messages.role, content: messages.content, model: messages.model, createdAt: messages.createdAt })
    .from(messages)
    .where(and(eq(messages.conversationId, row.conv.id), inArray(messages.status, ["complete", "stopped"]), inArray(messages.role, ["user", "assistant"])))
    .orderBy(asc(messages.createdAt)).limit(MAX_MESSAGES);
  return {
    title: row.conv.title,
    provider: row.conv.provider,
    model: row.conv.model,
    sharedAt: row.conv.sharedAt,
    sharedBy: (row.name ?? "").trim().split(/\s+/)[0] || "Someone",
    messages: rows.filter((m) => m.content.trim()),
  };
}

/** Public JSON for the app (no account needed to read a shared chat). */
export const shareApi = new Hono<AppEnv>();
shareApi.use("*", cors({ origin: "*", allowMethods: ["GET", "OPTIONS"] }));
shareApi.get("/:token", async (c) => {
  const chat = await loadSharedChat(c.get("db"), c.req.param("token"));
  if (!chat) return c.json({ error: "This link isn’t available. The owner may have stopped sharing it." }, 404);
  c.header("Cache-Control", "no-store");
  return c.json(chat);
});

/** Copies a shared chat into the signed-in user's account so they can keep chatting (mounted under /v1). */
export const shareContinue = new Hono<AppEnv>();
shareContinue.post("/shared/:token/continue", async (c) => {
  const db = c.get("db");
  const chat = await loadSharedChat(db, c.req.param("token"));
  if (!chat) throw new HttpError(404, "This link isn’t available. The owner may have stopped sharing it.");
  const userId = c.get("user").id;
  const [conv] = await db.insert(conversations).values({
    userId, title: `${chat.title}`.slice(0, 110), provider: chat.provider, model: chat.model,
  }).returning({ id: conversations.id });
  if (chat.messages.length) {
    await db.insert(messages).values(chat.messages.map((m) => ({
      conversationId: conv!.id, userId, role: m.role, content: m.content, model: m.model, provider: chat.provider, status: "complete",
      createdAt: m.createdAt,
    })));
  }
  return c.json({ conversationId: conv!.id }, 201);
});

/** Android App Links: lets the installed app open https://<api>/s/… links directly. */
export function assetLinks(c: Context<AppEnv>) {
  const fingerprints = (c.env.ANDROID_CERT_SHA256 ?? "").split(",").map((s) => s.trim().toUpperCase()).filter(Boolean);
  const pkg = c.env.ANDROID_PACKAGE?.trim() || "com.rabbitai.app";
  c.header("Cache-Control", "public, max-age=3600");
  return c.json(fingerprints.length
    ? [{ relation: ["delegate_permission/common.handle_all_urls"], target: { namespace: "android_app", package_name: pkg, sha256_cert_fingerprints: fingerprints } }]
    : []);
}

const fmtDate = (d: Date | null) => (d ? d.toLocaleDateString("en", { year: "numeric", month: "short", day: "numeric" }) : "");

export async function sharePage(c: Context<AppEnv>) {
  const token = c.req.param("token") ?? "";
  const chat = await loadSharedChat(c.get("db"), token);
  c.header("X-Robots-Tag", "noindex");
  c.header("Referrer-Policy", "no-referrer");
  return c.html(renderSharePage(chat, token, c.env), chat ? 200 : 404);
}

/** The shared-chat web page: a read-only chat view that hands off to the app to keep chatting. */
export function renderSharePage(chat: SharedChat | null, token: string, env: Pick<AppEnv["Bindings"], "BETTER_AUTH_URL" | "ANDROID_PACKAGE" | "APP_DOWNLOAD_URL">): string {
  if (!chat) {
    return page({ title: "Link unavailable", description: "This shared chat isn’t available.", body: `<div class="glass empty"><div class="logo big">🐰</div><h1>This link isn’t available</h1><p>The owner may have stopped sharing this chat.</p></div>` });
  }
  const pkg = env.ANDROID_PACKAGE?.trim() || "com.rabbitai.app";
  const download = env.APP_DOWNLOAD_URL?.trim() || "";
  const pageUrl = `${env.BETTER_AUTH_URL.replace(/\/+$/, "")}/s/${token}`;
  // Android: opens the app if installed, otherwise falls back to the download page (or stays here).
  const intent = `intent://open/s/${token}#Intent;scheme=rabbitai;package=${pkg};${download ? `S.browser_fallback_url=${encodeURIComponent(download)};` : ""}end`;
  const firstUser = chat.messages.find((m) => m.role === "user")?.content ?? "";
  const description = `${chat.sharedBy} shared a chat with Rabbit AI${firstUser ? `: “${firstUser.replace(/\s+/g, " ").slice(0, 140)}”` : ""}`;

  const bubbles = chat.messages.map((m, i) => m.role === "user"
    ? `<div class="msg user" style="--d:${Math.min(i, 12) * 40}ms"><div class="bubble you">${renderMarkdown(m.content)}</div></div>`
    : `<div class="msg ai" style="--d:${Math.min(i, 12) * 40}ms"><div class="avatar">🐰</div><div class="col"><div class="bubble glass">${renderMarkdown(m.content)}</div>${m.model ? `<div class="meta">${escapeHtml(m.model)}</div>` : ""}</div></div>`).join("");

  const body = `
<header class="glass bar">
  <a class="brand" href="${escapeHtml(pageUrl)}"><span class="logo">🐰</span><b>Rabbit AI</b></a>
  <a class="btn small" id="open" href="rabbitai://open/s/${escapeHtml(token)}" data-intent="${escapeHtml(intent)}">Open in app</a>
</header>
<section class="hero">
  <div class="chip">✦ Shared chat · read-only</div>
  <h1>${escapeHtml(chat.title)}</h1>
  <p class="sub">Shared by <b>${escapeHtml(chat.sharedBy)}</b>${chat.sharedAt ? ` · ${fmtDate(chat.sharedAt)}` : ""} · ${escapeHtml(chat.model)}</p>
</section>
<div class="thread">${bubbles || `<div class="glass empty"><p>This chat has no messages yet.</p></div>`}</div>
<div class="dock">
  <div class="glass composer">
    <div class="fake-input">Reply to continue this chat…</div>
    <a class="btn" id="continue" href="rabbitai://open/s/${escapeHtml(token)}" data-intent="${escapeHtml(intent)}">Continue in app →</a>
  </div>
  <p class="hint" id="hint">${download ? `Don’t have Rabbit AI? <a href="${escapeHtml(download)}">Get the app</a> to keep chatting.` : "Install the Rabbit AI app to keep chatting. Anyone can read this page."}</p>
</div>`;

  return page({ title: chat.title, description, url: pageUrl, body, download });
}

function page(o: { title: string; description: string; body: string; url?: string; download?: string }) {
  const t = escapeHtml(o.title);
  const d = escapeHtml(o.description);
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="robots" content="noindex"><title>${t} · Rabbit AI</title><meta name="description" content="${d}">
<meta property="og:type" content="article"><meta property="og:site_name" content="Rabbit AI"><meta property="og:title" content="${t}"><meta property="og:description" content="${d}">
${o.url ? `<meta property="og:url" content="${escapeHtml(o.url)}">` : ""}<meta name="twitter:card" content="summary"><meta name="theme-color" content="#eef0f5">
<style>
:root{color-scheme:light dark;--ink:#0b0b0c;--muted:#6c6a66;--bg:#eef0f5;--you1:#6366F1;--you2:#A855F7;--you3:#14B8A6}
@media (prefers-color-scheme:dark){:root{--ink:#f4f4f2;--muted:#9c9ba1;--bg:#07070a}}
*{box-sizing:border-box}html{scroll-behavior:smooth}
body{margin:0;font:16px/1.6 -apple-system,BlinkMacSystemFont,"SF Pro Text",Inter,"Segoe UI",system-ui,sans-serif;color:var(--ink);background:var(--bg);min-height:100vh;-webkit-font-smoothing:antialiased}
body:before{content:"";position:fixed;inset:-20%;z-index:-1;background:radial-gradient(40% 35% at 20% 20%,#9d8cf255,transparent 70%),radial-gradient(35% 30% at 80% 30%,#6fa8ec55,transparent 70%),radial-gradient(40% 35% at 50% 85%,#d08dbe44,transparent 70%);filter:blur(30px);animation:drift 24s ease-in-out infinite alternate}
@keyframes drift{to{transform:translate3d(4%,-3%,0) scale(1.08)}}
main{max-width:780px;margin:0 auto;padding:12px 16px 190px}
.glass{background:rgba(255,255,255,.4);-webkit-backdrop-filter:blur(24px) saturate(180%);backdrop-filter:blur(24px) saturate(180%);border:1px solid rgba(255,255,255,.6);box-shadow:inset 0 1px 0 rgba(255,255,255,.8),0 8px 30px rgba(20,20,40,.08);border-radius:22px}
@media (prefers-color-scheme:dark){.glass{background:rgba(255,255,255,.07);border-color:rgba(255,255,255,.14);box-shadow:inset 0 1px 0 rgba(255,255,255,.16),0 8px 30px rgba(0,0,0,.5)}}
.bar{display:flex;justify-content:space-between;align-items:center;padding:8px 8px 8px 14px;position:sticky;top:10px;z-index:5;border-radius:999px}
.brand{display:flex;align-items:center;gap:8px;color:inherit;text-decoration:none;font-size:15px}
.logo{display:inline-grid;place-items:center;width:30px;height:30px;border-radius:50%;background:linear-gradient(135deg,var(--you1),var(--you2) 55%,var(--you3));font-size:16px}
.logo.big{width:64px;height:64px;font-size:32px;margin:0 auto 12px}
.btn{display:inline-flex;align-items:center;gap:6px;padding:12px 20px;border-radius:999px;color:#fff;font-weight:700;font-size:15px;text-decoration:none;white-space:nowrap;
background:linear-gradient(120deg,var(--you1),var(--you2),var(--you3),var(--you2),var(--you1));background-size:300% 100%;animation:flow 6s linear infinite;box-shadow:0 8px 22px rgba(168,85,247,.35);transition:transform .2s cubic-bezier(.2,.8,.2,1.4)}
.btn:hover{transform:translateY(-1px) scale(1.03)}.btn:active{transform:scale(.96)}.btn.small{padding:8px 14px;font-size:13.5px}
@keyframes flow{to{background-position:300% 0}}
.hero{padding:26px 4px 8px;animation:in .6s cubic-bezier(.2,.8,.2,1) both}
.chip{display:inline-block;padding:5px 12px;border-radius:999px;font-size:12px;font-weight:700;letter-spacing:.4px;color:#7c3aed;background:rgba(168,85,247,.1);border:1px solid rgba(168,85,247,.25)}
h1{font-size:clamp(26px,5vw,36px);line-height:1.15;letter-spacing:-.8px;margin:12px 0 6px}
.sub{margin:0;color:var(--muted);font-size:14px}
.thread{margin-top:18px}
.msg{display:flex;gap:10px;margin:14px 0;animation:in .55s cubic-bezier(.2,.8,.2,1) both;animation-delay:var(--d)}
.msg.user{justify-content:flex-end}
@keyframes in{from{opacity:0;transform:translateY(12px) scale(.98);filter:blur(4px)}}
.avatar{flex:none;width:32px;height:32px;border-radius:50%;display:grid;place-items:center;background:linear-gradient(135deg,var(--you1),var(--you2) 55%,var(--you3));font-size:16px;margin-top:2px}
.col{min-width:0;max-width:calc(100% - 42px)}
.bubble{padding:12px 16px;overflow-wrap:anywhere;border-radius:20px}
.bubble.you{max-width:80%;color:#fff;background:linear-gradient(135deg,var(--you1),var(--you2));border-radius:20px 20px 6px 20px;box-shadow:0 6px 18px rgba(99,102,241,.25)}
.msg.ai .bubble{border-radius:6px 20px 20px 20px}
.meta{font-size:11.5px;color:var(--muted);margin:4px 0 0 6px}
.bubble h3{font-size:17px;margin:8px 0 4px}.bubble li{margin-left:18px}
.code{margin:10px 0;border-radius:14px;overflow:hidden;background:rgba(10,10,20,.88);color:#e9e9f2}
.code-bar{display:flex;justify-content:space-between;align-items:center;padding:6px 10px 6px 14px;font-size:12px;color:#a5a3b5;background:rgba(255,255,255,.06)}
.copy{border:0;border-radius:8px;padding:4px 10px;font-size:12px;cursor:pointer;color:#fff;background:rgba(255,255,255,.12)}
pre{margin:0;padding:12px 14px;overflow:auto;font-size:13px;line-height:1.5}code{font-family:ui-monospace,"SF Mono",Menlo,Consolas,monospace;font-size:.92em}
p code,.bubble>code{background:rgba(127,127,160,.16);padding:1px 6px;border-radius:6px}
a{color:inherit}
.dock{position:fixed;left:0;right:0;bottom:0;padding:12px 16px calc(14px + env(safe-area-inset-bottom));background:linear-gradient(to top,var(--bg) 55%,transparent);z-index:6}
.composer{max-width:780px;margin:0 auto;display:flex;align-items:center;gap:10px;padding:8px 8px 8px 18px;border-radius:999px}
.fake-input{flex:1;min-width:0;color:var(--muted);font-size:15px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.hint{max-width:780px;margin:8px auto 0;text-align:center;font-size:12.5px;color:var(--muted)}
.empty{padding:36px;text-align:center;margin-top:18vh}
@media (prefers-reduced-motion:reduce){*{animation:none!important;transition:none!important}}
</style></head><body><main>${o.body}</main>
<script>
(function(){
  var android=/Android/i.test(navigator.userAgent);
  // On Android use an intent:// URL: opens the app if installed, else the Play/download fallback.
  document.querySelectorAll('[data-intent]').forEach(function(a){
    if(android) a.href=a.getAttribute('data-intent');
    a.addEventListener('click',function(){
      if(android) return;
      var start=Date.now();
      setTimeout(function(){ if(Date.now()-start<1600 && document.visibilityState==='visible'){
        var h=document.getElementById('hint'); if(h){h.style.color='#7c3aed';h.textContent='Couldn’t open the app on this device. Install Rabbit AI to keep chatting.';}
      }},1200);
    });
  });
  document.querySelectorAll('.copy').forEach(function(b){
    b.addEventListener('click',function(){
      var code=b.closest('.code').querySelector('code').innerText;
      navigator.clipboard&&navigator.clipboard.writeText(code).then(function(){b.textContent='Copied';setTimeout(function(){b.textContent='Copy'},1500)});
    });
  });
})();
</script></body></html>`;
}
