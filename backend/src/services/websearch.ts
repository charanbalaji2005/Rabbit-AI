import { htmlToText } from "./extract";
import type { Env } from "../env";
import { compress } from "./compress";
import { keywords } from "./knowledge";
import { rerank } from "./rag";
import { validateProviderUrl } from "../lib/ssrf";

export interface WebResult {
  title: string;
  url: string;
  snippet: string;
  content?: string;
  domain?: string;
  favicon?: string;
}

const decorate = (r: WebResult): WebResult => {
  let domain = r.url;
  try { domain = new URL(r.url).hostname.replace(/^www\./, ""); } catch { /* keep url */ }
  return { ...r, domain, favicon: `https://icons.duckduckgo.com/ip3/${domain}.ico` };
};

const UA = "Mozilla/5.0 (compatible; RabbitAI/1.0; +https://rabbit-ai-api.onrender.com/bot)";

/** Parses DuckDuckGo's lite HTML results page. Exported for tests. */
export function parseDuckDuckGoHtml(html: string, max = 8): WebResult[] {
  const out: WebResult[] = [];
  const blocks = html.split(/<div[^>]+class="[^"]*result__body/).slice(1);
  for (const b of blocks) {
    const a = b.match(/<a[^>]+class="result__a"[^>]+href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/);
    if (!a) continue;
    let url = a[1]!.replace(/&amp;/g, "&");
    const redirect = url.match(/[?&]uddg=([^&]+)/);
    if (redirect) url = decodeURIComponent(redirect[1]!);
    if (url.startsWith("//")) url = `https:${url}`;
    if (!/^https?:\/\//.test(url) || /duckduckgo\.com\/y\.js/.test(url)) continue; // skip ads
    const snip = b.match(/class="result__snippet"[^>]*>([\s\S]*?)<\/a>/);
    out.push({ title: htmlToText(a[2]!), url, snippet: snip ? htmlToText(snip[1]!) : "" });
    if (out.length >= max) break;
  }
  return out;
}

async function instantAnswer(q: string): Promise<WebResult[]> {
  const res = await fetch(`https://api.duckduckgo.com/?q=${encodeURIComponent(q)}&format=json&no_html=1&skip_disambig=1`, {
    headers: { "User-Agent": UA }, signal: AbortSignal.timeout(6000),
  });
  if (!res.ok) return [];
  const j = (await res.json()) as {
    Heading?: string; AbstractText?: string; AbstractURL?: string; Answer?: string;
    RelatedTopics?: { Text?: string; FirstURL?: string }[];
  };
  const out: WebResult[] = [];
  if (j.AbstractText && j.AbstractURL) out.push({ title: j.Heading || q, url: j.AbstractURL, snippet: j.AbstractText });
  if (j.Answer) out.push({ title: "Instant answer", url: `https://duckduckgo.com/?q=${encodeURIComponent(q)}`, snippet: String(j.Answer) });
  for (const t of j.RelatedTopics ?? []) {
    if (t.Text && t.FirstURL && out.length < 5) out.push({ title: t.Text.split(" - ")[0]!.slice(0, 90), url: t.FirstURL, snippet: t.Text });
  }
  return out;
}

async function htmlResults(q: string): Promise<WebResult[]> {
  const res = await fetch("https://html.duckduckgo.com/html/", {
    method: "POST",
    headers: { "User-Agent": UA, "Content-Type": "application/x-www-form-urlencoded", Accept: "text/html" },
    body: `q=${encodeURIComponent(q)}&kl=wt-wt`,
    signal: AbortSignal.timeout(7000),
  });
  if (!res.ok) return [];
  return parseDuckDuckGoHtml(await res.text());
}

/** Picks the passage of a page that best matches the query. */
export function bestPassage(text: string, query: string, size = 1400): string {
  const q = new Set(keywords(query, 20));
  const paras = text.split(/\n{2,}/).map((p) => p.trim()).filter((p) => p.length > 60);
  if (!paras.length) return text.slice(0, size);
  const scored = paras.map((p, i) => ({ i, s: keywords(p, 80).filter((w) => q.has(w)).length }));
  scored.sort((a, b) => b.s - a.s);
  const start = scored[0]!.i;
  let out = "";
  for (let i = start; i < paras.length && out.length < size; i++) out += `${paras[i]}\n`;
  return out.slice(0, size);
}

async function readPage(url: string, query: string): Promise<string | undefined> {
  try {
    validateProviderUrl(url);
    const res = await fetch(url, { headers: { "User-Agent": UA, Accept: "text/html" }, signal: AbortSignal.timeout(4500), redirect: "follow" });
    const type = res.headers.get("content-type") ?? "";
    if (!res.ok || !type.includes("text/html")) return undefined;
    const html = (await res.text()).slice(0, 600_000);
    return bestPassage(htmlToText(html), query);
  } catch {
    return undefined;
  }
}

/**
 * DuckDuckGo web search. DuckDuckGo has no official full-results API: this uses the official
 * Instant Answer API plus the public lite HTML endpoint (best effort; it may rate-limit or block
 * datacenter IPs). Top pages are fetched and trimmed to their most relevant passage.
 */
export async function webSearch(query: string, opts: { deep?: boolean; env?: Env } = {}): Promise<{ results: WebResult[]; query: string; note?: string }> {
  const q = query.slice(0, 300);
  const [html, instant] = await Promise.all([htmlResults(q).catch(() => []), instantAnswer(q).catch(() => [])]);
  const seen = new Set<string>();
  let results = [...instant.slice(0, 1), ...html, ...instant.slice(1)].filter((r) => {
    const key = r.url.replace(/[#?].*$/, "");
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  }).slice(0, 8).map(decorate);
  // Rerank by relevance (free cross-encoder), then read only the top two pages.
  if (opts.env && results.length > 2) {
    const order = await rerank(opts.env, q, results.map((r) => `${r.title}\n${r.snippet}`), results.length);
    results = order.map((i) => results[i]!);
  }
  results = results.slice(0, 6);
  if (opts.deep !== false) {
    const pages = await Promise.all(results.slice(0, 2).map((r) => readPage(r.url, q)));
    pages.forEach((p, i) => { if (p) results[i]!.content = compress(p, q, 900); });
  }
  return { results, query: q, note: html.length ? undefined : "DuckDuckGo returned no full results (it may be limiting requests); only instant answers were available." };
}

const TIME_SENSITIVE = /\b(latest|today|tonight|yesterday|this (week|month|year)|current(ly)?|news|price|stock|weather|score|released?|announce[ds]?|who is|what is the (new|latest)|20(2[4-9]|3\d))\b/i;
export const looksTimeSensitive = (q: string) => TIME_SENSITIVE.test(q);

/** Compact web context: full passages for the top pages, snippets for the rest (~600–800 tokens). */
export function formatWeb(results: WebResult[]): string {
  return results.map((r, i) => `<web id="W${i + 1}" title="${r.title.replace(/"/g, "'").slice(0, 120)}" url="${r.url}">\n${(r.content ?? r.snippet).slice(0, 900).replace(/<\/?web[^>]*>/g, "")}\n</web>`).join("\n");
}
