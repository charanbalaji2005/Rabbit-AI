import { afterEach, describe, expect, it, vi } from "vitest";
import { searchRepos } from "../src/services/github";
import { githubQuery, ruleDecision } from "../src/services/tools";

const base = { hasHistory: false, searchMode: "auto" as const };

describe("GitHub repo search routing", () => {
  it("routes repo requests to github_search with 5–10 results", () => {
    expect(ruleDecision("Find GitHub repos for flutter state management", base)).toMatchObject({ tool: "github_search", count: 5, language: "Dart" });
    expect(ruleDecision("show me the top 8 open-source tools for web scraping in python", base)).toMatchObject({ tool: "github_search", count: 8, language: "Python" });
    expect(ruleDecision("give me 25 repositories about vector databases", base)).toMatchObject({ count: 10 });
    expect(ruleDecision("give me 2 repos for rust cli parsing", base)).toMatchObject({ count: 5, language: "Rust" });
  });
  it("doesn't trigger on unrelated mentions", () => {
    expect(ruleDecision("How do I push my code to GitHub?", base)).not.toMatchObject({ tool: "github_search" });
  });
  it("strips filler words from the query", () => {
    expect(githubQuery("Can you find the best GitHub repos for flutter state management").query).toBe("flutter state management");
  });
});

describe("searchRepos", () => {
  afterEach(() => vi.unstubAllGlobals());
  const item = (n: number) => ({ full_name: `o/r${n}`, html_url: `https://github.com/o/r${n}`, description: "d", stargazers_count: 100 - n, forks_count: 1, language: "Dart", topics: [], pushed_at: "2026-11-01T00:00:00Z", owner: { login: "o", avatar_url: "https://a/x" }, license: null });

  it("broadens a narrow search to reach at least 5 results", async () => {
    const calls: string[] = [];
    vi.stubGlobal("fetch", vi.fn(async (url: string) => {
      calls.push(decodeURIComponent(url));
      const items = calls.length === 1 ? [item(1), item(2)] : [item(2), item(3), item(4), item(5), item(6), item(7)];
      return new Response(JSON.stringify({ items }), { status: 200 });
    }));
    const r = await searchRepos("riverpod hooks", { count: 5, language: "Dart" });
    expect(r.results.map((x) => x.fullName)).toEqual(["o/r1", "o/r2", "o/r3", "o/r4", "o/r5"]);
    expect(r.broadened).toBe(true);
    expect(calls[0]).toContain('language:"Dart"');
    expect(calls[1]).toContain("riverpod OR hooks");
  });

  it("caps results at the requested count (max 10)", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => new Response(JSON.stringify({ items: Array.from({ length: 12 }, (_, i) => item(i)) }), { status: 200 })));
    expect((await searchRepos("ai agents", { count: 30 })).results).toHaveLength(10);
  });
});
