import { strToU8, zipSync } from "fflate";
import { describe, expect, it } from "vitest";
import { docxToText, extractText, htmlToText } from "../src/services/extract";
import { rankRepoFiles } from "../src/services/github";
import { explicitInstruction } from "../src/services/learning";
import { combine, parseModelGrade } from "../src/services/resume";
import { analyzeResume, quoteFound } from "../src/services/resume-metrics";
import { ruleDecision } from "../src/services/tools";
import { compress } from "../src/services/compress";
import { bestPassage, looksTimeSensitive, parseDuckDuckGoHtml } from "../src/services/websearch";

describe("DuckDuckGo parser", () => {
  const html = `
  <div class="result results_links results_links_deep web-result "><div class="links_main links_deep result__body">
    <h2 class="result__title"><a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fdocs.flutter.dev%2Fui&amp;rut=abc">Flutter <b>UI</b> docs</a></h2>
    <a class="result__snippet" href="x">Build <b>beautiful</b> apps &amp; more.</a></div></div>
  <div class="result"><div class="links_main result__body"><h2><a class="result__a" href="https://duckduckgo.com/y.js?ad_domain=x">Ad</a></h2></div></div>
  <div class="result"><div class="links_main result__body"><h2><a rel="nofollow" class="result__a" href="https://example.com/page">Example</a></h2><a class="result__snippet" href="y">Snippet two</a></div></div>`;
  it("decodes redirect links, strips tags, and skips ads", () => {
    expect(parseDuckDuckGoHtml(html)).toEqual([
      { title: "Flutter UI docs", url: "https://docs.flutter.dev/ui", snippet: "Build beautiful apps & more." },
      { title: "Example", url: "https://example.com/page", snippet: "Snippet two" },
    ]);
  });
  it("detects time-sensitive questions", () => {
    expect(looksTimeSensitive("What's the latest Flutter release?")).toBe(true);
    expect(looksTimeSensitive("Explain recursion")).toBe(false);
  });
  it("picks the most relevant passage", () => {
    const text = "Cookie banner text that is long enough to count as a paragraph here.\n\nRiverpod Notifier providers replace StateNotifier in Riverpod version two and later.";
    expect(bestPassage(text, "riverpod notifier")).toContain("Riverpod Notifier");
  });
});

describe("extraction", () => {
  it("reads DOCX paragraphs", () => {
    const xml = `<w:document><w:body><w:p><w:r><w:t>Jane Doe</w:t></w:r></w:p><w:p><w:r><w:t>Flutter &amp; Dart</w:t></w:r></w:p></w:body></w:document>`;
    const docx = zipSync({ "word/document.xml": strToU8(xml) });
    expect(docxToText(docx)).toBe("Jane Doe\nFlutter & Dart");
  });
  it("strips HTML scripts and tags", () => {
    expect(htmlToText("<p>Hello<script>x()</script> <b>world</b></p>")).toBe("Hello world");
  });
  it("rejects unsupported files", async () => {
    await expect(extractText("photo.png", new Uint8Array([1, 2]))).rejects.toThrow(/Supported files/);
  });
});

describe("GitHub file ranking", () => {
  it("puts README and docs first and skips vendored or lock files", () => {
    const r = rankRepoFiles([
      { path: "src/main.ts", size: 900 }, { path: "node_modules/x/index.js", size: 10 }, { path: "README.md", size: 3000 },
      { path: "package-lock.json", size: 50 }, { path: "docs/guide.md", size: 400 }, { path: "logo.png", size: 100 },
    ], 10).map((f) => f.path);
    expect(r).toEqual(["README.md", "docs/guide.md", "src/main.ts"]);
  });
});

describe("learning", () => {
  it("turns explicit teaching into instructions", () => {
    expect(explicitInstruction("Remember that I deploy on Cloudflare.")).toBe("I deploy on Cloudflare");
    expect(explicitInstruction("always use TypeScript for React code")).toBe("Always use TypeScript for React code");
    expect(explicitInstruction("How do I always win?")).toBeNull();
  });
});

const RESUME = `Priya Sharma
priya@example.com  +91 98765 43210  github.com/priyas  linkedin.com/in/priyas
Summary
Flutter engineer building fast mobile apps.
Experience
Senior Mobile Engineer, Acme (2022-2025)
- Shipped a Flutter banking app used by 120,000 customers with 4.8 rating
- Reduced cold start time by 38% by deferring plugin initialization
- Responsible for code reviews
- Led migration from Provider to Riverpod across 40 screens
Education
B.Tech Computer Science, 2021
Skills
Flutter, Dart, Riverpod, Firebase, REST, Git`;

describe("resume metrics", () => {
  it("measures quantified bullets, verbs, sections and keywords deterministically", () => {
    const m = analyzeResume(RESUME, "We need Flutter and Dart experience with CI/CD, Firebase and Kotlin. Flutter experts preferred.");
    expect(m.bullets).toBe(4);
    expect(m.quantifiedBullets).toBe(3);
    expect(m.actionVerbBullets).toBe(3);
    expect(m.weakPhrases).toEqual(["responsible for"]);
    expect(m.contact).toMatchObject({ email: true, phone: true, github: true, linkedin: true });
    expect(m.matchedKeywords).toEqual(expect.arrayContaining(["flutter", "dart", "firebase"]));
    expect(m.missingKeywords).toEqual(expect.arrayContaining(["ci/cd", "kotlin"]));
    expect(analyzeResume(RESUME)).toEqual(analyzeResume(RESUME));
  });
  it("verifies quotes against the resume text", () => {
    expect(quoteFound(RESUME, "Reduced cold start time by 38%")).toBe(true);
    expect(quoteFound(RESUME, "reduced the cold start time by 38 percent")).toBe(false);
    expect(quoteFound(RESUME, "Won the national hackathon in 2023")).toBe(false);
  });
  it("blends scores and drops strengths whose evidence is invented", () => {
    const judged = parseModelGrade(`ok {"summary":"Strong","sections":[{"name":"Impact & results","score":9,"comment":"c","quote":"Reduced cold start time by 38%"},{"name":"Projects","score":9,"comment":"c","quote":"built a rocket in my garage"}],"strengths":[{"point":"Real impact","quote":"used by 120,000 customers"},{"point":"Fake award","quote":"Won the national hackathon"}],"improvements":[]}`);
    const g = combine(RESUME, analyzeResume(RESUME), judged);
    expect(g.strengths).toEqual(["Real impact"]);
    expect(g.sections.find((s) => s.name === "Projects")!.score).toBe(6);
    expect(g.sections.some((s) => s.name === "ATS readiness")).toBe(true);
    expect(g.overall).toBeGreaterThan(40);
    expect(g.overall).toBeLessThanOrEqual(100);
  });
});

describe("tool routing rules", () => {
  const base = { hasHistory: true, searchMode: "auto" as const };
  it("detects regenerate with a modifier, share and unshare without a model call", () => {
    expect(ruleDecision("try again but shorter", base)).toMatchObject({ tool: "regenerate", modifier: "but shorter" });
    expect(ruleDecision("Can you share this chat with my team?", base)).toMatchObject({ tool: "share" });
    expect(ruleDecision("stop sharing this", base)).toMatchObject({ tool: "unshare" });
  });
  it("skips search for code and small talk, searches when asked, asks the model when unsure", () => {
    expect(ruleDecision("thanks!", base)).toMatchObject({ tool: "none" });
    expect(ruleDecision("Fix this bug in my function", base)).toMatchObject({ tool: "none" });
    expect(ruleDecision("search the web for flutter 4 release date", base)).toMatchObject({ tool: "web_search" });
    expect(ruleDecision("Who is the CEO of Groq?", base)).toBe("ask_model");
    expect(ruleDecision("Who is the CEO of Groq?", { ...base, searchMode: "off" })).toMatchObject({ tool: "none" });
  });
});

describe("context compression", () => {
  it("keeps the most relevant sentences within budget", () => {
    const text = "Intro about the company and its long history of making things. Riverpod Notifier replaces StateNotifier in version two. Unrelated paragraph about office snacks and parking. Use ref.watch inside build methods for Riverpod providers.";
    const out = compress(text, "riverpod notifier ref.watch", 140);
    expect(out.length).toBeLessThanOrEqual(150);
    expect(out).toContain("Riverpod Notifier");
  });
});

import { renderMarkdown } from "../src/routes/share";
import { parseDataset } from "../src/services/tuning";

describe("share page rendering", () => {
  it("escapes HTML and renders code, bold and links safely", () => {
    const html = renderMarkdown('Hi <script>alert(1)</script> **bold** [x](https://a.dev)\n```js\nconst a = "<b>";\n```');
    expect(html).not.toContain("<script>");
    expect(html).toContain("&lt;script&gt;");
    expect(html).toContain("<strong>bold</strong>");
    expect(html).toContain('href="https://a.dev"');
    expect(html).toContain("<pre><code>const a = &quot;&lt;b&gt;&quot;;");
  });
});

describe("dataset import", () => {
  it("reads JSONL, OpenAI chat format and CSV", () => {
    expect(parseDataset('{"input":"a","output":"b"}\n{"messages":[{"role":"user","content":"q"},{"role":"assistant","content":"r"}]}')).toEqual([{ input: "a", output: "b" }, { input: "q", output: "r" }]);
    expect(parseDataset('input,output\n"Hello, there","Hi ""friend"""\nplain,row')).toEqual([{ input: "Hello, there", output: 'Hi "friend"' }, { input: "plain", output: "row" }]);
  });
});
