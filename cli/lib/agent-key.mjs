// Agent API key tools (public API, /api/v1): teach an agent from a repo or file, import a
// GitHub repo, grade a resume, and key-based chat. Keys: nx_live_… from an agent's API tab.
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, statSync } from "node:fs";
import { basename, extname, join, resolve } from "node:path";
import { argv, env, stdin, stdout } from "node:process";
import * as config from "./config.mjs";
import { brand, c, fail, gradient, ok, secret } from "./ui.mjs";

const TEXT_EXT = new Set([".md", ".mdx", ".txt", ".rst", ".js", ".mjs", ".cjs", ".ts", ".tsx", ".jsx", ".py", ".go", ".rs", ".java", ".kt", ".swift", ".dart", ".rb", ".php", ".cs", ".c", ".cc", ".cpp", ".h", ".hpp", ".vue", ".svelte", ".sql", ".yml", ".yaml", ".toml", ".json", ".sh", ".css", ".scss", ".html"]);
const SKIP = /(^|\/)(node_modules|dist|build|out|vendor|\.git|\.next|coverage|__pycache__|\.venv|Pods|\.dart_tool)\//;
const LOCK = /(package-lock\.json|yarn\.lock|pnpm-lock\.yaml|Cargo\.lock|poetry\.lock|\.min\.(js|css)|\.map)$/;
const die = fail;

function keyBase() {
  return `${config.server()}/api/v1`;
}

async function api(path, init = {}) {
  const key = config.agentKey();
  if (!key) die("This command uses an agent API key. Run `rabbit key` to add one (create it in the agent’s API tab).");
  let res;
  try {
    res = await fetch(`${keyBase()}${path}`, { ...init, headers: { Authorization: `Bearer ${key}`, ...(init.headers ?? {}) } });
  } catch {
    die(`Can’t reach ${keyBase()}.`);
  }
  if (!res.ok) {
    let msg = `HTTP ${res.status}`;
    try { const j = await res.json(); msg = j.error?.message ?? j.error ?? msg; } catch { /* not json */ }
    die(msg);
  }
  return res;
}

export async function* streamKeyChat(messages) {
  const res = await api("/chat/completions", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ messages, stream: true }) });
  const decoder = new TextDecoder();
  let buf = "";
  for await (const part of res.body) {
    buf += decoder.decode(part, { stream: true });
    let i;
    while ((i = buf.indexOf("\n")) >= 0) {
      const line = buf.slice(0, i).trim();
      buf = buf.slice(i + 1);
      if (!line.startsWith("data:")) continue;
      const data = line.slice(5).trim();
      if (data === "[DONE]") return;
      const j = JSON.parse(data);
      if (j.error) die(j.error.message);
      const t = j.choices?.[0]?.delta?.content;
      if (t) yield t;
    }
  }
}

function flag(name) {
  const i = argv.indexOf(`--${name}`);
  return i > 0 ? argv[i + 1] : undefined;
}

/** `rabbit key` — save an agent API key for the knowledge / github / resume commands. */
export async function setKey() {
  const key = (await secret(`${brand("?")} Agent API key ${c.dim("(nx_live_…)")}: `))?.trim();
  if (!key?.startsWith("nx_live_")) die("That doesn’t look like an agent key (nx_live_…). Create one in the agent’s API tab.");
  config.save({ key });
  const j = await (await api("/models")).json();
  ok(`Key saved for agent ${gradient(j.data?.[0]?.name ?? "agent")}`);
}

export async function keyWhoami() {
  console.log((await (await api("/models")).json()).data?.[0]);
}

/** Key-based one-shot answer (used by `rabbit ask` when you aren't signed in to an account). */
export async function keyAsk(q) {
  if (!q) {
    if (stdin.isTTY) die('Usage: rabbit ask "question"');
    q = readFileSync(0, "utf8");
  }
  for await (const t of streamKeyChat([{ role: "user", content: q }])) stdout.write(t);
  stdout.write("\n");
}

function gitFiles(dir) {
  try {
    return execFileSync("git", ["ls-files", "--cached", "--others", "--exclude-standard"], { cwd: dir, encoding: "utf8" }).split("\n").filter(Boolean);
  } catch {
    die("`knowledge push` needs a git repository (so .gitignore is respected).");
  }
}

function rank(paths) {
  const score = (p) => /^readme/i.test(p) ? 0 : /(^|\/)readme|^docs\//i.test(p) ? 1 : /\.(md|mdx|rst|txt)$/i.test(p) ? 2 : /(^|\/)(src|lib|app)\//.test(p) ? 3 : 4 + p.split("/").length;
  return paths.filter((p) => TEXT_EXT.has(extname(p).toLowerCase()) && !SKIP.test(p) && !LOCK.test(p)).sort((a, b) => score(a) - score(b));
}

function bundle(files, maxBytes = 850_000) {
  let out = "";
  let used = 0;
  for (const f of files) {
    if (out.length > maxBytes) break;
    out += `### FILE: ${f.path}\n${f.text.slice(0, maxBytes - out.length)}\n\n`;
    used++;
  }
  return { content: out, used };
}

async function pushKnowledge(title, content) {
  const res = await api("/knowledge", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ title, content, sourceType: "cli" }) });
  return res.json();
}

export async function knowledgePush(dirArg) {
  const dir = resolve(dirArg ?? ".");
  const paths = rank(gitFiles(dir)).filter((p) => { try { return statSync(join(dir, p)).size < 150_000; } catch { return false; } });
  const files = paths.map((p) => ({ path: p, text: readFileSync(join(dir, p), "utf8") }));
  const { content, used } = bundle(files);
  if (!used) die("No text or source files found.");
  const title = `${basename(dir)} (local)`;
  const r = await pushKnowledge(title, content);
  console.log(c.green(`✓ Taught “${title}”: ${used} files → ${r.chunks} passages${r.embedded ? " (embedded)" : " (keyword search only)"}`));
}

export async function knowledgeAdd(file) {
  if (!file || !existsSync(file)) die("Usage: rabbit knowledge add <file>");
  const form = new FormData();
  form.append("file", new Blob([readFileSync(file)]), basename(file));
  const r = await (await api("/knowledge/upload", { method: "POST", body: form })).json();
  console.log(c.green(`✓ Added ${basename(file)}: ${r.chunks} passages`));
}

function githubToken() {
  if (env.GITHUB_TOKEN || env.GH_TOKEN) return env.GITHUB_TOKEN ?? env.GH_TOKEN;
  try {
    return execFileSync("gh", ["auth", "token"], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim() || undefined;
  } catch {
    return undefined; // public repos still work, with lower rate limits
  }
}

async function gh(path, token, raw = false) {
  const res = await fetch(`https://api.github.com${path}`, {
    headers: { "User-Agent": "rabbit-ai-cli", Accept: raw ? "application/vnd.github.raw+json" : "application/vnd.github+json", ...(token ? { Authorization: `Bearer ${token}` } : {}) },
  });
  if (!res.ok) die(`GitHub ${res.status} for ${path}${res.status === 404 ? " (private repo? run `gh auth login`)" : ""}`);
  return raw ? res.text() : res.json();
}

export async function githubImport(repo) {
  if (!/^[\w.-]+\/[\w.-]+$/.test(repo ?? "")) die("Usage: rabbit github import <owner/repo> [--branch name] [--max 60]");
  const token = githubToken();
  console.log(c.dim(token ? "Using your GitHub credentials (gh / GITHUB_TOKEN)." : "No GitHub token found; public access only."));
  const info = await gh(`/repos/${repo}`, token);
  const ref = flag("branch") ?? info.default_branch;
  const tree = await gh(`/repos/${repo}/git/trees/${encodeURIComponent(ref)}?recursive=1`, token);
  const max = Number(flag("max") ?? 60);
  const picked = rank(tree.tree.filter((t) => t.type === "blob" && t.size < 150_000).map((t) => t.path)).slice(0, max);
  const files = [];
  for (const [i, p] of picked.entries()) {
    stdout.write(`\r${c.dim(`Fetching ${i + 1}/${picked.length}`)}`);
    files.push({ path: p, text: await gh(`/repos/${repo}/contents/${p.split("/").map(encodeURIComponent).join("/")}?ref=${encodeURIComponent(ref)}`, token, true) });
  }
  stdout.write("\n");
  const { content, used } = bundle(files);
  const r = await pushKnowledge(`${repo}@${ref}`, `${info.description ? `${repo}: ${info.description}\n\n` : ""}${content}`);
  console.log(c.green(`✓ Imported ${used} files from ${repo}@${ref} → ${r.chunks} passages`));
}

export async function resumeGrade(file) {
  if (!file || !existsSync(file)) die("Usage: rabbit resume grade <resume.pdf|docx> [--job jd.txt] [--github user] [--json]");
  const form = new FormData();
  form.append("file", new Blob([readFileSync(file)]), basename(file));
  const job = flag("job");
  if (job) form.append("jobDescription", existsSync(job) ? readFileSync(job, "utf8") : job);
  if (flag("github")) form.append("githubUsername", flag("github"));
  console.log(c.dim("Grading…"));
  const r = await (await api("/resume/grade", { method: "POST", body: form })).json();
  if (argv.includes("--json")) return console.log(JSON.stringify(r, null, 2));
  const g = r.result;
  const bar = (n, of) => "█".repeat(Math.round((n / of) * 20)).padEnd(20, "░");
  console.log(`\n${c.bold(`${g.overall}/100`)}  ${g.verdict.toUpperCase()}\n${g.summary}\n`);
  for (const s of g.sections) console.log(`${s.name.padEnd(24)} ${bar(s.score, 10)} ${s.score}/10  ${c.dim(s.comment)}`);
  console.log(`\n${c.green("Strengths")}\n${g.strengths.map((x) => `  + ${x}`).join("\n")}`);
  console.log(`\n${c.red("Improve")}\n${g.improvements.map((x) => `  - ${x}`).join("\n")}`);
  if (g.atsKeywords?.missing?.length) console.log(`\n${c.cyan("Missing keywords")}: ${g.atsKeywords.missing.join(", ")}`);
  console.log(c.dim(`\nCorrect this grade in the Rabbit AI app (Resume grader) to train the agent. id=${r.id}`));
}
