import { asc, eq, inArray, and } from "drizzle-orm";
import type { Context } from "hono";
import { escapeHtml } from "../auth";
import { conversations, messages } from "../db/schema";
import type { AppEnv } from "../env";

/** Minimal, safe Markdown → HTML for shared chats (everything is escaped first). */
export function renderMarkdown(src: string): string {
  const blocks = src.replace(/\n\n<attachment name="([^"]*)">[\s\S]*?<\/attachment>/g, "\n\n📎 $1").split(/```/);
  return blocks.map((b, i) => {
    if (i % 2 === 1) {
      const body = b.replace(/^[\w+-]*\n/, "");
      return `<pre><code>${escapeHtml(body)}</code></pre>`;
    }
    return escapeHtml(b)
      .replace(/`([^`\n]+)`/g, "<code>$1</code>")
      .replace(/\*\*([^*\n]+)\*\*/g, "<strong>$1</strong>")
      .replace(/^#{1,3} (.+)$/gm, "<h3>$1</h3>")
      .replace(/^[-*] (.+)$/gm, "<li>$1</li>")
      .replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '<a href="$2" rel="nofollow noopener" target="_blank">$1</a>')
      .replace(/\n/g, "<br>");
  }).join("");
}

export async function sharePage(c: Context<AppEnv>) {
  const db = c.get("db");
  const token = c.req.param("token") ?? "";
  const [conv] = /^[\w-]{12,64}$/.test(token) ? await db.select().from(conversations).where(eq(conversations.shareToken, token)).limit(1) : [];
  if (!conv) return c.html(page("Link unavailable", `<div class="glass empty"><h1>This link isn’t available</h1><p>The owner may have stopped sharing this chat.</p></div>`), 404);
  const rows = await db.select().from(messages)
    .where(and(eq(messages.conversationId, conv.id), inArray(messages.status, ["complete", "stopped"])))
    .orderBy(asc(messages.createdAt)).limit(400);
  const body = rows.filter((m) => m.content.trim()).map((m) => `<div class="msg ${m.role}"><div class="bubble ${m.role === "user" ? "glass tint" : "glass"}">${renderMarkdown(m.content)}</div></div>`).join("");
  c.header("X-Robots-Tag", "noindex");
  return c.html(page(conv.title, `<header class="glass bar"><b>✦ Rabbit AI</b><span>Shared chat · read-only</span></header><h1>${escapeHtml(conv.title)}</h1>${body}<footer>Shared ${conv.sharedAt?.toISOString().slice(0, 10) ?? ""} · Built with Rabbit AI</footer>`));
}

function page(title: string, content: string) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex"><title>${escapeHtml(title)} · Rabbit AI</title>
<style>
:root{color-scheme:light dark;--ink:#0b0b0c;--muted:#6c6a66;--bg:#eef0f5}
@media (prefers-color-scheme:dark){:root{--ink:#f4f4f2;--muted:#9c9ba1;--bg:#07070a}}
*{box-sizing:border-box}body{margin:0;font:16px/1.6 -apple-system,BlinkMacSystemFont,"SF Pro Text",Inter,system-ui,sans-serif;color:var(--ink);background:var(--bg);min-height:100vh}
body:before{content:"";position:fixed;inset:-20%;z-index:-1;background:radial-gradient(40% 35% at 20% 20%,#9d8cf255,transparent 70%),radial-gradient(35% 30% at 80% 30%,#6fa8ec55,transparent 70%),radial-gradient(40% 35% at 50% 85%,#d08dbe44,transparent 70%);filter:blur(30px);animation:drift 24s ease-in-out infinite alternate}
@keyframes drift{to{transform:translate3d(4%,-3%,0) scale(1.08)}}
main{max-width:760px;margin:0 auto;padding:16px 18px 64px}
.glass{background:rgba(255,255,255,.22);-webkit-backdrop-filter:blur(24px) saturate(180%);backdrop-filter:blur(24px) saturate(180%);border:1px solid rgba(255,255,255,.55);box-shadow:inset 0 1px 0 rgba(255,255,255,.75),inset 0 -1px 0 rgba(255,255,255,.15),0 8px 32px rgba(0,0,0,.08);border-radius:22px}
@media (prefers-color-scheme:dark){.glass{background:rgba(255,255,255,.07);border-color:rgba(255,255,255,.14);box-shadow:inset 0 1px 0 rgba(255,255,255,.18),0 8px 32px rgba(0,0,0,.5)}}
.tint{background:rgba(20,20,24,.78);color:#fff;border-color:rgba(255,255,255,.18)}
.bar{display:flex;justify-content:space-between;align-items:center;padding:12px 18px;position:sticky;top:10px;z-index:2;border-radius:999px;font-size:14px}.bar span{color:var(--muted)}
h1{font-size:30px;letter-spacing:-.6px;margin:28px 4px 18px}
.msg{display:flex;margin:12px 0;animation:in .5s cubic-bezier(.2,.8,.2,1) both}.msg.user{justify-content:flex-end}
@keyframes in{from{opacity:0;transform:translateY(10px) scale(.98);filter:blur(4px)}}
.bubble{padding:12px 16px;max-width:88%;overflow-wrap:anywhere}.msg.user .bubble{max-width:78%}
pre{background:rgba(0,0,0,.06);padding:12px;border-radius:12px;overflow:auto;font-size:13px}code{font-family:ui-monospace,Menlo,monospace;font-size:.92em}
a{color:inherit}footer{color:var(--muted);text-align:center;font-size:13px;margin-top:40px}
.empty{padding:32px;text-align:center;margin-top:20vh}
</style></head><body><main>${content}</main></body></html>`;
}
