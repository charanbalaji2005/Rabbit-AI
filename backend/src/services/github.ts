import { and, eq } from "drizzle-orm";
import type { DB } from "../db/client";
import { providerKeys } from "../db/schema";
import type { Env } from "../env";
import { decryptSecret } from "../lib/crypto";
import { HttpError } from "../lib/errors";
import { vaultAad } from "./credentials";

const API = "https://api.github.com";
const CODE_EXT = /\.(md|mdx|markdown|txt|rst|[cm]?[jt]sx?|py|go|rs|java|kt|swift|dart|rb|php|cs|c|cc|cpp|h|hpp|vue|svelte|sql|ya?ml|toml|json|sh|css|scss)$/i;
const SKIP = /(^|\/)(node_modules|dist|build|out|vendor|\.git|\.next|coverage|__pycache__|\.venv|Pods|\.dart_tool)\//;
const LOCK = /(package-lock\.json|yarn\.lock|pnpm-lock\.yaml|Cargo\.lock|poetry\.lock|\.min\.(js|css)|\.map)$/;

export async function githubToken(db: DB, env: Env, userId: string): Promise<string | undefined> {
  const [row] = await db.select().from(providerKeys).where(and(eq(providerKeys.userId, userId), eq(providerKeys.provider, "github"))).limit(1);
  return row ? decryptSecret(row.ciphertext, row.iv, env.KEY_ENCRYPTION_SECRET, vaultAad(userId, "github")) : undefined;
}

export async function gh<T>(path: string, token?: string, raw = false): Promise<T> {
  const res = await fetch(`${API}${path}`, {
    headers: {
      "User-Agent": "Rabbit-AI",
      Accept: raw ? "application/vnd.github.raw+json" : "application/vnd.github+json",
      "X-GitHub-Api-Version": "2022-11-28",
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    signal: AbortSignal.timeout(10_000),
  });
  if (res.status === 401) throw new HttpError(422, "GitHub rejected your token. Reconnect GitHub with a valid token.");
  if (res.status === 403 || res.status === 429) throw new HttpError(429, "GitHub rate limit reached. Connect a token for higher limits, or try later.");
  if (res.status === 404) throw new HttpError(404, "Not found on GitHub (or it's private and your token can't see it).");
  if (!res.ok) throw new HttpError(502, `GitHub returned ${res.status}.`);
  return (raw ? res.text() : res.json()) as Promise<T>;
}

/** Ranks files so docs and entry points are imported first. Exported for tests. */
export function rankRepoFiles(files: { path: string; size: number }[], max: number): { path: string; size: number }[] {
  const score = (p: string) => {
    const l = p.toLowerCase();
    if (/^readme/.test(l)) return 0;
    if (/(^|\/)readme/.test(l) || l.startsWith("docs/")) return 1;
    if (/\.(md|mdx|rst|txt)$/.test(l)) return 2;
    if (/(^|\/)(src|lib|app)\//.test(l)) return 3;
    return 4 + l.split("/").length;
  };
  return files
    .filter((f) => CODE_EXT.test(f.path) && !SKIP.test(f.path) && !LOCK.test(f.path) && f.size > 0 && f.size < 120_000)
    .sort((a, b) => score(a.path) - score(b.path) || a.size - b.size)
    .slice(0, max);
}

export async function fetchRepoFiles(repo: string, token: string | undefined, env: Env, branch?: string) {
  if (!/^[\w.-]+\/[\w.-]+$/.test(repo)) throw new HttpError(400, "Use the owner/name format, e.g. vercel/next.js");
  const info = await gh<{ default_branch: string; private: boolean; description: string | null }>(`/repos/${repo}`, token);
  const ref = branch || info.default_branch;
  const tree = await gh<{ tree: { path: string; type: string; size?: number }[]; truncated: boolean }>(
    `/repos/${repo}/git/trees/${encodeURIComponent(ref)}?recursive=1`, token);
  const max = Number(env.GITHUB_IMPORT_MAX_FILES ?? 25);
  const picked = rankRepoFiles(tree.tree.filter((t) => t.type === "blob").map((t) => ({ path: t.path, size: t.size ?? 0 })), max);
  let budget = 450_000;
  const files: { path: string; text: string }[] = [];
  for (const f of picked) {
    if (budget <= 0) break;
    const text = await gh<string>(`/repos/${repo}/contents/${f.path.split("/").map(encodeURIComponent).join("/")}?ref=${encodeURIComponent(ref)}`, token, true).catch(() => "");
    if (text.trim()) {
      files.push({ path: f.path, text: text.slice(0, budget) });
      budget -= text.length;
    }
  }
  return { ref, description: info.description, files, considered: tree.tree.length };
}

export interface GithubProfileSummary {
  login: string;
  name: string | null;
  bio: string | null;
  publicRepos: number;
  followers: number;
  topLanguages: string[];
  topRepos: { name: string; description: string | null; stars: number; language: string | null; updated: string }[];
}

export async function githubProfile(username: string, token?: string): Promise<GithubProfileSummary> {
  if (!/^[a-z\d](?:[a-z\d-]{0,38})$/i.test(username)) throw new HttpError(400, "That isn't a valid GitHub username.");
  const [u, repos] = await Promise.all([
    gh<{ login: string; name: string | null; bio: string | null; public_repos: number; followers: number }>(`/users/${username}`, token),
    gh<{ name: string; description: string | null; stargazers_count: number; language: string | null; fork: boolean; pushed_at: string }[]>(
      `/users/${username}/repos?sort=pushed&per_page=50`, token),
  ]);
  const own = repos.filter((r) => !r.fork);
  const langs = new Map<string, number>();
  own.forEach((r) => r.language && langs.set(r.language, (langs.get(r.language) ?? 0) + 1));
  return {
    login: u.login, name: u.name, bio: u.bio, publicRepos: u.public_repos, followers: u.followers,
    topLanguages: [...langs.entries()].sort((a, b) => b[1] - a[1]).slice(0, 6).map(([l]) => l),
    topRepos: own.sort((a, b) => b.stargazers_count - a.stargazers_count).slice(0, 8)
      .map((r) => ({ name: r.name, description: r.description, stars: r.stargazers_count, language: r.language, updated: r.pushed_at.slice(0, 10) })),
  };
}

export interface RepoResult {
  fullName: string;
  url: string;
  description: string | null;
  stars: number;
  forks: number;
  language: string | null;
  topics: string[];
  updated: string;
  owner: string;
  avatar: string;
  license: string | null;
}

/**
 * GitHub repository search (official REST API). Returns between 5 and 10 results when
 * GitHub has them: if the first query is too narrow, it broadens once (OR of key terms,
 * no language filter). Uses the user's token when connected for higher rate limits.
 */
export async function searchRepos(query: string, opts: { count?: number; language?: string; token?: string } = {}): Promise<{ results: RepoResult[]; query: string; broadened: boolean }> {
  const count = Math.min(10, Math.max(5, opts.count ?? 5));
  const run = async (q: string) => {
    const j = await gh<{ items: Record<string, unknown>[] }>(`/search/repositories?q=${encodeURIComponent(q)}&sort=stars&order=desc&per_page=${Math.max(count, 10)}`, opts.token);
    return j.items.map((r) => {
      const owner = r.owner as { login: string; avatar_url: string };
      return {
        fullName: String(r.full_name), url: String(r.html_url), description: (r.description as string | null) ?? null,
        stars: Number(r.stargazers_count ?? 0), forks: Number(r.forks_count ?? 0), language: (r.language as string | null) ?? null,
        topics: ((r.topics as string[] | undefined) ?? []).slice(0, 5), updated: String(r.pushed_at ?? r.updated_at ?? "").slice(0, 10),
        owner: owner.login, avatar: `${owner.avatar_url}${owner.avatar_url.includes("?") ? "&" : "?"}s=64`,
        license: ((r.license as { spdx_id?: string } | null)?.spdx_id ?? null),
      } satisfies RepoResult;
    });
  };
  const base = query.trim() || "awesome";
  const strict = `${base} in:name,description,topics archived:false${opts.language ? ` language:"${opts.language}"` : ""}`;
  let results = await run(strict);
  let broadened = false;
  if (results.length < 5) {
    const terms = base.split(/\s+/).filter((t) => t.length > 2).slice(0, 4);
    const loose = `${terms.length > 1 ? terms.join(" OR ") : base} archived:false`;
    const more = await run(loose);
    const seen = new Set(results.map((r) => r.fullName));
    results = [...results, ...more.filter((r) => !seen.has(r.fullName))];
    broadened = true;
  }
  return { results: results.slice(0, count), query: strict, broadened };
}

export function formatRepos(results: RepoResult[]): string {
  return results.map((r, i) => `<repo id="R${i + 1}" name="${r.fullName}" url="${r.url}" stars="${r.stars}" language="${r.language ?? ""}" updated="${r.updated}">${(r.description ?? "").replace(/<[^>]*>/g, "").slice(0, 240)}</repo>`).join("\n");
}
