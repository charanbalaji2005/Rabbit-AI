import type { Env } from "../env";
import { looksTimeSensitive } from "./websearch";
import { serverKey } from "./key-pool";

export type ToolName = "none" | "web_search" | "github_search" | "regenerate" | "share" | "unshare" | "image";

export interface ToolDecision {
  tool: ToolName;
  /** Search query (web_search). */
  query?: string;
  /** The message rewritten to stand alone, used for better retrieval on follow-ups. */
  standalone?: string;
  /** Extra instruction for regenerate, e.g. "shorter", "in Spanish". */
  modifier?: string;
  /** github_search: how many repos to show (5–10) and an optional language filter. */
  count?: number;
  language?: string;
  via: "rule" | "model" | "setting";
}

const REGEN = /^(?:please\s+)?(?:regenerate|retry|try again|redo|re-?do it|another (?:answer|version|try)|answer (?:that )?again|give me (?:a )?(?:different|another) (?:answer|version)|rewrite (?:that|it|your (?:last )?(?:answer|reply)))\b[\s,:.!-]*(.*)$/is;
const SHARE = /\b(?:share (?:this|the|my) (?:chat|conversation|thread)|(?:create|make|get|give me|generate) (?:a )?(?:share|sharing|public) link|share link for (?:this|the) (?:chat|conversation))\b/i;
const UNSHARE = /\b(?:stop sharing|unshare|revoke (?:the )?(?:share |public )?link|make (?:this|the|it|my) (?:chat |conversation )?private|disable (?:the )?share link)\b/i;
// "create an image of…", "draw a cat", "generate a logo for…"
const IMAGE = /^(?:(?:please|can you|could you|pls|hey)[\s,]+)*(?:(?:generate|create|make|draw|paint|design|render|produce|imagine)\b.{0,24}?\b(?:image|picture|photo|pic|drawing|illustration|art(?:work)?|logo|wallpaper|portrait|sketch|poster|icon)s?\b|(?:draw|imagine)\b)/i;
const IMAGE_LEAD = /^(?:(?:please|can you|could you|pls|hey)[\s,]+)*(?:generate|create|make|draw|paint|design|render|produce|imagine)\s+(?:me\s+)?(?:an?\s+|the\s+|some\s+)?(?:(?:ai\s+)?(?:image|picture|photo|pic|drawing|illustration|art(?:work)?|wallpaper|portrait|sketch|poster)s?\s+)?(?:of|showing|with|for|that shows)?\s*/i;

/** Prompt for image generation from a request like "create an image of a red fox". Exported for tests. */
export function imagePrompt(message: string): string {
  const p = message.trim().replace(IMAGE_LEAD, "").replace(/[.!?]+$/, "").trim();
  return (p || message.trim()).slice(0, 500);
}

const NO_SEARCH = /^(?:hi|hello|hey|thanks|thank you|ok|okay|cool|great|nice|yes|no|sure)\b[!. ]*$/i;
const FACTUAL = /\b(?:who|what|when|where|which|how (?:much|many|old|tall|far)|price|cost|compare|vs\.?|versus|news|release|launched|ceo|founder|population|weather|score|stock|rate|best .* (?:in|for) 20\d\d|look up|search (?:for|the web)|google|find (?:me )?(?:info|information|sources))\b/i;
const NOT_WEB = /```|\b(?:code|function|bug|error|stack ?trace|refactor|regex|sql|write (?:me )?(?:a|an)|draft|rewrite|translate|summari[sz]e (?:this|the following)|poem|story|essay|explain (?:this|the following)|my (?:resume|cv|document|file))\b/i;

const GITHUB = /\b(?:github|git ?hub|repos?|repositor(?:y|ies)|open[- ]source (?:projects?|librar(?:y|ies)|tools?|alternatives?))\b/i;
const LANGS: Record<string, string> = {
  python: "Python", javascript: "JavaScript", typescript: "TypeScript", dart: "Dart", flutter: "Dart", rust: "Rust", go: "Go", golang: "Go",
  java: "Java", kotlin: "Kotlin", swift: "Swift", "c++": "C++", cpp: "C++", "c#": "C#", ruby: "Ruby", php: "PHP", elixir: "Elixir", scala: "Scala",
};
const FILLER = /\b(?:please|can you|could you|find|search|look up|show|give|list|get|me|some|the|a|an|top|best|good|popular|great|on|in|from|for|with|github|git ?hub|repos?|repositor(?:y|ies)|open[- ]source|projects?|librar(?:y|ies)|tools?|written|using|that|which|links?|\d+)\b/gi;

/** Builds a GitHub search from a natural request: count clamped to 5–10, language detected. Exported for tests. */
export function githubQuery(message: string): { query: string; count: number; language?: string } {
  const n = Number(message.match(/\b(\d{1,2})\b/)?.[1] ?? 5);
  const count = Math.min(10, Math.max(5, Number.isFinite(n) ? n : 5));
  const lower = message.toLowerCase();
  const langKey = Object.keys(LANGS).find((k) => new RegExp(`(?<![\\w+#])${k.replace(/[+#]/g, "\\$&")}(?![\\w+#])`).test(lower));
  const query = message.replace(FILLER, " ").replace(/[^\w\s.+#-]/g, " ").replace(/\s+/g, " ").trim().slice(0, 120);
  return { query: query || message.slice(0, 80), count, language: langKey ? LANGS[langKey] : undefined };
}

/** Free rules handle the obvious cases with zero tokens. Exported for tests. */
export function ruleDecision(message: string, opts: { hasHistory: boolean; searchMode: "off" | "auto" | "always" }): ToolDecision | "ask_model" {
  const m = message.trim();
  if (m.length < 600 && IMAGE.test(m)) return { tool: "image", query: imagePrompt(m), via: "rule" };
  const regen = m.length < 200 ? m.match(REGEN) : null;
  if (regen && opts.hasHistory) return { tool: "regenerate", modifier: regen[1]?.trim() || undefined, via: "rule" };
  if (opts.hasHistory && UNSHARE.test(m)) return { tool: "unshare", via: "rule" };
  if (opts.hasHistory && SHARE.test(m)) return { tool: "share", via: "rule" };
  if (GITHUB.test(m) && /\b(?:find|search|look|show|give|list|recommend|suggest|best|top|any|which|what|popular|alternatives?)\b/i.test(m)) {
    const g = githubQuery(m);
    return { tool: "github_search", query: g.query, count: g.count, language: g.language, via: "rule" };
  }
  if (opts.searchMode === "off" || NO_SEARCH.test(m) || m.length < 8) return { tool: "none", via: "rule" };
  if (opts.searchMode === "always") return { tool: "web_search", query: m.slice(0, 200), via: "setting" };
  if (/\b(?:search (?:the web|online|for)|look (?:it |this )?up|google it)\b/i.test(m)) return { tool: "web_search", query: m.replace(/\b(?:please|search (?:the web|online)( for)?|look (?:it |this )?up|google it)\b/gi, "").trim().slice(0, 200) || m, via: "rule" };
  if (NOT_WEB.test(m) && !looksTimeSensitive(m)) return { tool: "none", via: "rule" };
  if (looksTimeSensitive(m) || FACTUAL.test(m) || (opts.hasHistory && m.length < 80)) return "ask_model";
  return { tool: "none", via: "rule" };
}

const ROUTER_PROMPT = `You route a chat message. Reply with JSON only:
{"search":true|false,"query":"web query, max 8 words","standalone":"the user's message rewritten to make sense without the previous turn"}
search=true only if a good answer needs live or recent web information: news, recent releases, current prices or stats, specific people/companies/products, or the user asks to look something up. search=false for coding, math, writing, advice, opinions, timeless knowledge, or questions about the user's own files.`;

export async function smallModel(env: Env, system: string, user: string, maxTokens = 70): Promise<string | null> {
  const messages = [{ role: "system", content: system }, { role: "user", content: user }];
  try {
    if (env.AI) {
      const r = (await env.AI.run("@cf/meta/llama-3.1-8b-instruct" as Parameters<Ai["run"]>[0], { messages, max_tokens: maxTokens, temperature: 0 } as never)) as { response?: string };
      if (r.response) return r.response;
    }
    const groqKey = await serverKey(env, "groq");
    if (groqKey) {
      const res = await fetch("https://api.groq.com/openai/v1/chat/completions", {
        method: "POST",
        headers: { Authorization: `Bearer ${groqKey}`, "Content-Type": "application/json" },
        // llama-3.1-8b-instant was retired by Groq; gpt-oss-20b is fast and reliable at JSON with low reasoning.
        body: JSON.stringify({ model: "openai/gpt-oss-20b", messages, max_tokens: Math.max(maxTokens, 160), temperature: 0, reasoning_effort: "low", response_format: { type: "json_object" } }),
        signal: AbortSignal.timeout(4000),
      });
      if (res.ok) return ((await res.json()) as { choices: { message: { content: string } }[] }).choices[0]?.message.content ?? null;
    }
  } catch { /* fall through */ }
  return null;
}

/**
 * Decides which backend tool (if any) handles a message. Rules first; only ambiguous
 * cases cost a tiny call (~100 input tokens, ≤70 output) to a free 8B model, which
 * also rewrites follow-ups into standalone queries for retrieval.
 */
export async function decideTools(env: Env, input: { message: string; lastAssistant?: string; hasHistory: boolean; searchMode: "off" | "auto" | "always" }): Promise<ToolDecision> {
  const rule = ruleDecision(input.message, input);
  if (rule !== "ask_model") return rule;
  const user = `${input.lastAssistant ? `Previous assistant turn: ${input.lastAssistant.slice(0, 220).replace(/\s+/g, " ")}\n` : ""}User: ${input.message.slice(0, 400)}`;
  const raw = await smallModel(env, ROUTER_PROMPT, user);
  if (!raw) return looksTimeSensitive(input.message) ? { tool: "web_search", query: input.message.slice(0, 200), via: "rule" } : { tool: "none", via: "rule" };
  try {
    const j = JSON.parse(raw.slice(raw.indexOf("{"), raw.lastIndexOf("}") + 1)) as { search?: boolean; query?: string; standalone?: string };
    const standalone = typeof j.standalone === "string" && j.standalone.length > 3 ? j.standalone.slice(0, 400) : undefined;
    return j.search
      ? { tool: "web_search", query: (j.query || standalone || input.message).slice(0, 200), standalone, via: "model" }
      : { tool: "none", standalone, via: "model" };
  } catch {
    return { tool: "none", via: "rule" };
  }
}
